import "dart:async";
import "dart:convert";
import "dart:io";

import "package:crypto/crypto.dart";
import "package:flow/entity/account.dart";
import "package:flow/entity/category.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/entity/transaction_tag.dart";
import "package:flow/objectbox.dart";
import "package:flow/objectbox/objectbox.g.dart";
import "package:flow/services/cloud/cloud_service.dart";
import "package:flutter/foundation.dart" hide Category;
import "package:logging/logging.dart";
import "package:path/path.dart" as path;
import "package:supabase_flutter/supabase_flutter.dart";

final Logger _log = Logger("CloudSyncService");

enum CloudSyncStatus { idle, syncing, error, offline }

/// Two-way sync between the local ObjectBox database and Flow Cloud.
///
/// * Every entity is stored remotely as its regular `toJson()` (the same
///   format as backups), keyed by `uuid`.
/// * Local changes are detected by hashing each entity's JSON and comparing it
///   with the hash recorded at the last successful sync, so no schema change
///   is required in ObjectBox.
/// * Writes use optimistic concurrency (`push_changes` RPC with `base_rev`).
///   On conflict the cloud version wins and is pulled back.
/// * Realtime notifications + local database watchers trigger syncs, so the
///   web app and other devices see changes within seconds.
class CloudSyncService {
  static CloudSyncService? _instance;

  factory CloudSyncService() => _instance ??= CloudSyncService._internal();

  CloudSyncService._internal();

  static const Duration _debounce = Duration(seconds: 3);
  static const Duration _periodic = Duration(minutes: 5);
  static const int _pageSize = 1000;
  static const int _pushChunk = 200;

  final ValueNotifier<CloudSyncStatus> status = ValueNotifier(
    CloudSyncStatus.idle,
  );
  final ValueNotifier<DateTime?> lastSyncedAt = ValueNotifier(null);
  final ValueNotifier<String?> lastError = ValueNotifier(null);

  late final List<_EntityAdapter> _adapters = [
    _EntityAdapter<Account>(
      type: "account",
      box: () => ObjectBox().box<Account>(),
      uuidOf: (e) => e.uuid,
      idOf: (e) => e.id,
      setId: (e, id) => e.id = id,
      toJson: (e) => e.toJson(),
      fromJson: Account.fromJson,
      byUuid: (uuid) => Account_.uuid.equals(uuid),
      byNaturalKey: (e) => Account_.name.equals(e.name),
    ),
    _EntityAdapter<Category>(
      type: "category",
      box: () => ObjectBox().box<Category>(),
      uuidOf: (e) => e.uuid,
      idOf: (e) => e.id,
      setId: (e, id) => e.id = id,
      toJson: (e) => e.toJson(),
      fromJson: Category.fromJson,
      byUuid: (uuid) => Category_.uuid.equals(uuid),
      byNaturalKey: (e) => Category_.name.equals(e.name),
    ),
    _EntityAdapter<TransactionTag>(
      type: "transactionTag",
      box: () => ObjectBox().box<TransactionTag>(),
      uuidOf: (e) => e.uuid,
      idOf: (e) => e.id,
      setId: (e, id) => e.id = id,
      toJson: (e) => e.toJson(),
      fromJson: TransactionTag.fromJson,
      byUuid: (uuid) => TransactionTag_.uuid.equals(uuid),
    ),
    _EntityAdapter<Transaction>(
      type: "transaction",
      box: () => ObjectBox().box<Transaction>(),
      uuidOf: (e) => e.uuid,
      idOf: (e) => e.id,
      setId: (e, id) => e.id = id,
      toJson: (e) => e.toJson(),
      fromJson: Transaction.fromJson,
      byUuid: (uuid) => Transaction_.uuid.equals(uuid),
      resolveRelations: _resolveTransactionRelations,
    ),
  ];

  _SyncState? _state;
  bool _running = false;
  bool _syncing = false;
  bool _syncAgain = false;

  /// Set while remote changes are written locally, so the DB watchers don't
  /// schedule a pointless push of what we just pulled.
  bool _applyingRemote = false;

  Timer? _debounceTimer;
  Timer? _periodicTimer;
  RealtimeChannel? _channel;
  final List<StreamSubscription> _watchers = [];

  SupabaseClient get _client => CloudService().client;

  Future<void> start() async {
    if (_running || !CloudService().isSignedIn) return;
    _running = true;
    _log.info("Starting cloud sync");

    for (final adapter in _adapters) {
      _watchers.add(
        adapter.watch().listen((_) {
          if (!_applyingRemote) schedule();
        }),
      );
    }

    _channel = _client
        .channel("flow-sync")
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: "public",
          table: "sync_entities",
          callback: (_) => schedule(delay: const Duration(milliseconds: 500)),
        )
        .subscribe();

    _periodicTimer = Timer.periodic(_periodic, (_) => schedule());

    await syncNow();
  }

  Future<void> stop() async {
    _running = false;
    _debounceTimer?.cancel();
    _periodicTimer?.cancel();
    for (final watcher in _watchers) {
      await watcher.cancel();
    }
    _watchers.clear();
    if (_channel != null) {
      await _client.removeChannel(_channel!);
      _channel = null;
    }
  }

  void schedule({Duration delay = _debounce}) {
    if (!_running) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () => unawaited(syncNow()));
  }

  /// Pulls remote changes, then pushes local ones. Coalesces concurrent calls.
  Future<void> syncNow() async {
    if (!CloudService().isSignedIn) return;
    if (_syncing) {
      _syncAgain = true;
      return;
    }

    _syncing = true;
    status.value = CloudSyncStatus.syncing;
    try {
      do {
        _syncAgain = false;
        final _SyncState state = await _loadState();
        await _pull(state);
        final List<Map<String, dynamic>> conflicts = await _push(state);
        if (conflicts.isNotEmpty) await _pullConflicts(state, conflicts);
        await state.save();
      } while (_syncAgain);

      lastSyncedAt.value = DateTime.now();
      lastError.value = null;
      status.value = CloudSyncStatus.idle;
    } on SocketException catch (e) {
      _log.info("Offline, will retry later", e);
      status.value = CloudSyncStatus.offline;
    } catch (e, stackTrace) {
      _log.severe("Cloud sync failed", e, stackTrace);
      lastError.value = e.toString();
      status.value = CloudSyncStatus.error;
    } finally {
      _syncing = false;
    }
  }

  /// Whether the cloud already holds data for this user (used to decide
  /// between "upload this device" and "replace this device" on first connect).
  Future<bool> remoteHasData() async {
    final List<dynamic> rows = await _client
        .from("sync_entities")
        .select("uuid")
        .eq("deleted", false)
        .limit(1);
    return rows.isNotEmpty;
  }

  /// Deletes local accounts, categories, tags and transactions, then downloads
  /// everything from the cloud.
  Future<void> replaceLocalWithCloud() async {
    _applyingRemote = true;
    try {
      await ObjectBox().box<Transaction>().removeAllAsync();
      await ObjectBox().box<TransactionTag>().removeAllAsync();
      await ObjectBox().box<Category>().removeAllAsync();
      await ObjectBox().box<Account>().removeAllAsync();
    } finally {
      _applyingRemote = false;
    }
    final _SyncState state = await _loadState();
    state.reset();
    await state.save();
    await start();
    await syncNow();
  }

  /// Whether this device has already synced with [userId]'s cloud.
  static Future<bool> hasSyncedBefore(String userId) =>
      _SyncState._file(userId).exists();

  Future<_SyncState> _loadState() async {
    final String userId = CloudService().user.value!.id;
    if (_state?.userId == userId) return _state!;
    _state = await _SyncState.load(userId);
    return _state!;
  }

  Future<void> _pull(_SyncState state) async {
    // Download everything first so relations can be resolved regardless of
    // the order in which rows were last modified.
    final List<Map<String, dynamic>> rows = [];
    int cursor = state.cursor;
    while (true) {
      final List<Map<String, dynamic>> page = await _client
          .from("sync_entities")
          .select("entity_type, uuid, data, deleted, rev")
          .gt("rev", cursor)
          .order("rev", ascending: true)
          .limit(_pageSize);
      rows.addAll(page);
      if (page.length < _pageSize) break;
      cursor = (page.last["rev"] as num).toInt();
    }

    if (rows.isEmpty) return;

    _applyingRemote = true;
    try {
      for (final adapter in _adapters) {
        final Iterable<Map<String, dynamic>> ofType = rows.where(
          (row) => row["entity_type"] == adapter.type,
        );
        for (final row in ofType) {
          _applyRemoteRow(state, adapter, row);
        }
      }
    } finally {
      _applyingRemote = false;
    }

    state.cursor = rows
        .map((row) => (row["rev"] as num).toInt())
        .fold(state.cursor, (a, b) => a > b ? a : b);
    _log.info("Pulled ${rows.length} change(s), cursor ${state.cursor}");
  }

  void _applyRemoteRow(
    _SyncState state,
    _EntityAdapter adapter,
    Map<String, dynamic> row,
  ) {
    final String uuid = row["uuid"] as String;
    final String key = "${adapter.type}/$uuid";
    final int rev = (row["rev"] as num).toInt();

    // Our own write echoing back
    if (state.rows[key]?.rev == rev) return;

    try {
      if (row["deleted"] == true || row["data"] == null) {
        adapter.removeByUuid(uuid);
        state.rows.remove(key);
        return;
      }

      final Map<String, dynamic> data = Map<String, dynamic>.from(
        row["data"] as Map,
      );
      final String hash = adapter.upsertFromJson(data);
      state.rows[key] = _RowState(rev, hash);
    } catch (e, stackTrace) {
      _log.warning("Failed to apply remote $key", e, stackTrace);
    }
  }

  /// Re-downloads rows the server refused because they changed remotely
  /// since our last pull: the cloud version wins.
  Future<void> _pullConflicts(
    _SyncState state,
    List<Map<String, dynamic>> conflicts,
  ) async {
    _applyingRemote = true;
    try {
      for (final adapter in _adapters) {
        final List<String> uuids = conflicts
            .where((conflict) => conflict["entity_type"] == adapter.type)
            .map((conflict) => conflict["uuid"] as String)
            .toList();
        if (uuids.isEmpty) continue;

        final List<Map<String, dynamic>> rows = await _client
            .from("sync_entities")
            .select("entity_type, uuid, data, deleted, rev")
            .eq("entity_type", adapter.type)
            .inFilter("uuid", uuids);
        for (final row in rows) {
          _applyRemoteRow(state, adapter, row);
        }
      }
    } finally {
      _applyingRemote = false;
    }
  }

  /// Returns the conflicts reported by the server.
  Future<List<Map<String, dynamic>>> _push(_SyncState state) async {
    final List<Map<String, dynamic>> changes = [];
    final Map<String, String> hashes = {};

    for (final adapter in _adapters) {
      final Set<String> localKeys = {};
      for (final _LocalEntity local in adapter.allLocal()) {
        final String key = "${adapter.type}/${local.uuid}";
        localKeys.add(key);
        if (state.rows[key]?.hash == local.hash) continue;

        hashes[key] = local.hash;
        changes.add({
          "entity_type": adapter.type,
          "uuid": local.uuid,
          "data": local.json,
          "deleted": false,
          "base_rev": state.rows[key]?.rev,
        });
      }

      // Known remotely but gone locally → tombstone
      final Iterable<String> removed = state.rows.keys
          .where((key) => key.startsWith("${adapter.type}/"))
          .where((key) => !localKeys.contains(key))
          .toList();
      for (final String key in removed) {
        changes.add({
          "entity_type": adapter.type,
          "uuid": key.substring(adapter.type.length + 1),
          "data": null,
          "deleted": true,
          "base_rev": state.rows[key]!.rev,
        });
      }
    }

    if (changes.isEmpty) return const [];

    final String writer = await CloudService().deviceId();
    final List<Map<String, dynamic>> conflicts = [];

    for (int i = 0; i < changes.length; i += _pushChunk) {
      final List<Map<String, dynamic>> chunk = changes.sublist(
        i,
        (i + _pushChunk).clamp(0, changes.length),
      );
      final dynamic result = await _client.rpc(
        "push_changes",
        params: {"changes": chunk, "writer": writer},
      );

      final Map<String, dynamic> response = Map<String, dynamic>.from(
        result as Map,
      );
      final Set<String> deletedKeys = chunk
          .where((change) => change["deleted"] == true)
          .map((change) => "${change["entity_type"]}/${change["uuid"]}")
          .toSet();

      for (final applied in (response["applied"] as List)) {
        final String key = "${applied["entity_type"]}/${applied["uuid"]}";
        if (deletedKeys.contains(key)) {
          state.rows.remove(key);
        } else {
          state.rows[key] = _RowState(
            (applied["rev"] as num).toInt(),
            hashes[key]!,
          );
        }
      }
      for (final conflict in (response["conflicts"] as List)) {
        conflicts.add(Map<String, dynamic>.from(conflict as Map));
      }
    }

    _log.info(
      "Pushed ${changes.length} change(s), ${conflicts.length} conflict(s)",
    );
    return conflicts;
  }

  static void _resolveTransactionRelations(Transaction transaction) {
    final String? accountUuid = transaction.accountUuid;
    if (accountUuid != null) {
      final Query<Account> query = ObjectBox()
          .box<Account>()
          .query(Account_.uuid.equals(accountUuid))
          .build();
      final int? accountId = query.findIds().firstOrNull;
      query.close();
      if (accountId == null) {
        throw StateError("Missing account $accountUuid");
      }
      transaction.account.targetId = accountId;
    }

    final String? categoryUuid = transaction.categoryUuid;
    if (categoryUuid != null) {
      final Query<Category> query = ObjectBox()
          .box<Category>()
          .query(Category_.uuid.equals(categoryUuid))
          .build();
      transaction.category.targetId = query.findIds().firstOrNull ?? 0;
      query.close();
    }

    final List<String> tagUuids = transaction.tagsUuids ?? const [];
    if (tagUuids.isNotEmpty) {
      final Query<TransactionTag> query = ObjectBox()
          .box<TransactionTag>()
          .query(TransactionTag_.uuid.oneOf(tagUuids))
          .build();
      transaction.setTags(query.find());
      query.close();
    }
  }
}

class _LocalEntity {
  final String uuid;
  final Map<String, dynamic> json;
  final String hash;

  const _LocalEntity(this.uuid, this.json, this.hash);
}

String _hashJson(Map<String, dynamic> json) =>
    sha1.convert(utf8.encode(jsonEncode(json))).toString();

class _EntityAdapter<T> {
  final String type;
  final Box<T> Function() box;
  final String Function(T) uuidOf;
  final int Function(T) idOf;
  final void Function(T, int) setId;
  final Map<String, dynamic> Function(T) toJson;
  final T Function(Map<String, dynamic>) fromJson;
  final Condition<T> Function(String uuid) byUuid;

  /// Unique, user-visible key (e.g. account name). When a remote entity
  /// collides with a local one on it, the local entity adopts the remote uuid
  /// instead of failing (typical when two devices created the same default
  /// accounts/categories before connecting).
  final Condition<T> Function(T)? byNaturalKey;
  final void Function(T)? resolveRelations;

  _EntityAdapter({
    required this.type,
    required this.box,
    required this.uuidOf,
    required this.idOf,
    required this.setId,
    required this.toJson,
    required this.fromJson,
    required this.byUuid,
    this.byNaturalKey,
    this.resolveRelations,
  });

  Stream<void> watch() => box().query().watch().map((_) {});

  Iterable<_LocalEntity> allLocal() => box().getAll().map((entity) {
    final Map<String, dynamic> json = toJson(entity);
    return _LocalEntity(uuidOf(entity), json, _hashJson(json));
  });

  T? _findOne(Condition<T> condition) {
    final Query<T> query = box().query(condition).build();
    final T? found = query.findFirst();
    query.close();
    return found;
  }

  void removeByUuid(String uuid) {
    final T? existing = _findOne(byUuid(uuid));
    if (existing != null) box().remove(idOf(existing));
  }

  /// Writes the remote JSON locally and returns the hash of the entity as it
  /// now serializes locally (so it isn't pushed back).
  String upsertFromJson(Map<String, dynamic> json) {
    final T entity = fromJson(json);
    final T? existing =
        _findOne(byUuid(uuidOf(entity))) ??
        (byNaturalKey == null ? null : _findOne(byNaturalKey!(entity)));
    setId(entity, existing == null ? 0 : idOf(existing));
    resolveRelations?.call(entity);

    final int id = box().put(entity);
    final T stored = box().get(id) as T;
    return _hashJson(toJson(stored));
  }
}

class _RowState {
  final int rev;
  final String hash;

  const _RowState(this.rev, this.hash);
}

class _SyncState {
  final String userId;
  int cursor;
  final Map<String, _RowState> rows;

  _SyncState(this.userId, this.cursor, this.rows);

  static File _file(String userId) => File(
    path.join(ObjectBox.appDataDirectory, "cloud_sync_state_$userId.json"),
  );

  static Future<_SyncState> load(String userId) async {
    try {
      final File file = _file(userId);
      if (await file.exists()) {
        final Map<String, dynamic> json = jsonDecode(await file.readAsString());
        final Map<String, dynamic> rows = Map<String, dynamic>.from(
          json["rows"] as Map,
        );
        return _SyncState(
          userId,
          (json["cursor"] as num).toInt(),
          rows.map((key, value) {
            final List<dynamic> pair = value as List;
            return MapEntry(
              key,
              _RowState((pair[0] as num).toInt(), pair[1] as String),
            );
          }),
        );
      }
    } catch (e) {
      _log.warning("Corrupt sync state, starting over", e);
    }
    return _SyncState(userId, 0, {});
  }

  void reset() {
    cursor = 0;
    rows.clear();
  }

  Future<void> save() async {
    final File file = _file(userId);
    final File temp = File("${file.path}.tmp");
    await temp.writeAsString(
      jsonEncode({
        "cursor": cursor,
        "rows": rows.map(
          (key, value) => MapEntry(key, [value.rev, value.hash]),
        ),
      }),
    );
    await temp.rename(file.path);
  }
}
