import "dart:async";

import "package:flow/services/cloud/ai_settings.dart";
import "package:flutter/material.dart";
import "package:url_launcher/url_launcher.dart";

/// Translates a key of the `ai.*` group, e.g. `"title"`.
typedef AiStrings = String Function(String key);

/// Settings for reading bank e-mails with AI: the user's own OpenCode Go API
/// key and the primary/fallback models, picked from the image-capable models
/// of the OpenCode Go catalog.
///
/// Shared by the app (Preferences › Flow Cloud) and the web companion, which
/// pass their own translations through [strings].
class AiSettingsCard extends StatefulWidget {
  final AiSettingsRepository repository;
  final AiStrings strings;

  const AiSettingsCard({
    super.key,
    required this.repository,
    required this.strings,
  });

  @override
  State<AiSettingsCard> createState() => _AiSettingsCardState();
}

class _AiSettingsCardState extends State<AiSettingsCard> {
  final TextEditingController _key = TextEditingController();

  AiSettings? _settings;
  List<OpenCodeModel>? _models;
  Object? _modelsError;
  bool _busy = false;

  String _t(String key) => widget.strings(key);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadModels());
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final AiSettings settings = await widget.repository.load();
      if (mounted) setState(() => _settings = settings);
    } catch (e) {
      _toast("${_t("error")}: $e");
    }
  }

  Future<void> _loadModels() async {
    setState(() => _modelsError = null);
    try {
      final List<OpenCodeModel> models = await widget.repository
          .fetchImageModels();
      if (mounted) setState(() => _models = models);
    } catch (e) {
      if (mounted) setState(() => _modelsError = e);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      await _load();
      _toast(done);
    } catch (e) {
      _toast("${_t("error")}: $e");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveKey() async {
    if (_key.text.trim().isEmpty) return;
    await _run(() async {
      await widget.repository.saveApiKey(_key.text);
      _key.clear();
    }, _t("keySaved"));
  }

  Future<void> _saveModels({String? model, String? fallbackModel}) => _run(
    () => widget.repository.saveModels(
      model: model ?? _settings?.model,
      fallbackModel: fallbackModel ?? _settings?.fallbackModel,
    ),
    _t("saved"),
  );

  @override
  Widget build(BuildContext context) {
    final AiSettings? settings = _settings;
    final TextTheme text = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16.0,
          children: [
            Row(
              spacing: 12.0,
              children: [
                const Icon(Icons.auto_awesome_rounded),
                Expanded(child: Text(_t("title"), style: text.titleMedium)),
              ],
            ),
            Text(_t("description"), style: text.bodyMedium),
            if (settings == null)
              const Center(child: CircularProgressIndicator())
            else ...[
              _ApiKeyField(
                controller: _key,
                keyHint: settings.keyHint,
                busy: _busy,
                strings: widget.strings,
                onSave: _saveKey,
                onRemove: () =>
                    _run(widget.repository.removeApiKey, _t("keyRemoved")),
              ),
              _Capabilities(
                settings: settings,
                enabled: !_busy,
                strings: widget.strings,
                onChanged: (capability, value) => _run(
                  () => widget.repository.saveCapability(
                    settings,
                    capability,
                    value,
                  ),
                  _t("saved"),
                ),
              ),
              _ModelPickers(
                models: _models,
                error: _modelsError,
                settings: settings,
                enabled: !_busy,
                strings: widget.strings,
                onRetry: _loadModels,
                onPrimary: (id) => _saveModels(model: id),
                onFallback: (id) => _saveModels(fallbackModel: id),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the AI may do, each one switchable. Translations use the keys
/// `capabilities`, `cap.<name>`, `cap.<name>.hint` and `cap.requires`.
class _Capabilities extends StatelessWidget {
  final AiSettings settings;
  final bool enabled;
  final AiStrings strings;
  final void Function(AiCapability capability, bool value) onChanged;

  const _Capabilities({
    required this.settings,
    required this.enabled,
    required this.strings,
    required this.onChanged,
  });

  static const Map<AiCapability, IconData> _icons = {
    AiCapability.createTransactions: Icons.receipt_long_rounded,
    AiCapability.assignCategories: Icons.category_rounded,
    AiCapability.createCategories: Icons.create_new_folder_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(strings("capabilities"), style: text.titleSmall),
        for (final AiCapability capability in AiCapability.values)
          Builder(
            builder: (context) {
              final AiCapability? requires = capability.requires;
              final bool blocked =
                  requires != null && !settings.isEnabled(requires);
              final String hint = strings("cap.${capability.name}.hint");
              return SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(_icons[capability]),
                title: Text(strings("cap.${capability.name}")),
                subtitle: Text(
                  blocked
                      ? "$hint\n${strings("cap.requires").replaceAll("{name}", strings("cap.${requires.name}"))}"
                      : hint,
                ),
                isThreeLine: blocked,
                value: settings.isEnabled(capability),
                onChanged: !enabled || blocked
                    ? null
                    : (value) => onChanged(capability, value),
              );
            },
          ),
      ],
    );
  }
}

class _ApiKeyField extends StatelessWidget {
  final TextEditingController controller;
  final String? keyHint;
  final bool busy;
  final AiStrings strings;
  final VoidCallback onSave;
  final VoidCallback onRemove;

  const _ApiKeyField({
    required this.controller,
    required this.keyHint,
    required this.busy,
    required this.strings,
    required this.onSave,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final String? hint = keyHint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8.0,
      children: [
        TextField(
          controller: controller,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          enabled: !busy,
          onSubmitted: (_) => onSave(),
          decoration: InputDecoration(
            labelText: strings("apiKey"),
            hintText: hint == null
                ? strings("apiKeyPlaceholder")
                : "••••••••$hint",
            helperText: hint == null
                ? strings("noKey")
                : strings("keyStored").replaceAll("{hint}", hint),
            helperMaxLines: 3,
            border: const OutlineInputBorder(),
          ),
        ),
        Wrap(
          spacing: 8.0,
          runSpacing: 8.0,
          children: [
            FilledButton.icon(
              onPressed: busy ? null : onSave,
              icon: const Icon(Icons.key_rounded),
              label: Text(strings("saveKey")),
            ),
            if (hint != null)
              OutlinedButton(
                onPressed: busy ? null : onRemove,
                child: Text(strings("removeKey")),
              ),
            TextButton.icon(
              onPressed: () => unawaited(
                launchUrl(
                  AiSettingsRepository.docsUrl,
                  mode: LaunchMode.externalApplication,
                ),
              ),
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(strings("getKey")),
            ),
          ],
        ),
      ],
    );
  }
}

class _ModelPickers extends StatelessWidget {
  final List<OpenCodeModel>? models;
  final Object? error;
  final AiSettings settings;
  final bool enabled;
  final AiStrings strings;
  final VoidCallback onRetry;
  final ValueChanged<String> onPrimary;
  final ValueChanged<String> onFallback;

  const _ModelPickers({
    required this.models,
    required this.error,
    required this.settings,
    required this.enabled,
    required this.strings,
    required this.onRetry,
    required this.onPrimary,
    required this.onFallback,
  });

  @override
  Widget build(BuildContext context) {
    final List<OpenCodeModel>? models = this.models;
    if (error != null) {
      return Row(
        spacing: 8.0,
        children: [
          Expanded(child: Text(strings("modelsError"))),
          TextButton(onPressed: onRetry, child: Text(strings("retry"))),
        ],
      );
    }
    if (models == null) return const LinearProgressIndicator();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16.0,
      children: [
        _ModelPicker(
          label: strings("primaryModel"),
          models: models,
          selected: settings.model ?? AiSettingsRepository.defaultModel,
          defaultId: AiSettingsRepository.defaultModel,
          enabled: enabled,
          strings: strings,
          onSelected: onPrimary,
        ),
        _ModelPicker(
          label: strings("fallbackModel"),
          models: models,
          selected:
              settings.fallbackModel ??
              AiSettingsRepository.defaultFallbackModel,
          defaultId: AiSettingsRepository.defaultFallbackModel,
          enabled: enabled,
          strings: strings,
          onSelected: onFallback,
        ),
        Text(
          strings("imageOnly"),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// A searchable dropdown of the catalog. The default model is marked, and a
/// saved model that left the catalog is still shown so the choice is visible.
class _ModelPicker extends StatelessWidget {
  final String label;
  final List<OpenCodeModel> models;
  final String selected;
  final String defaultId;
  final bool enabled;
  final AiStrings strings;
  final ValueChanged<String> onSelected;

  const _ModelPicker({
    required this.label,
    required this.models,
    required this.selected,
    required this.defaultId,
    required this.enabled,
    required this.strings,
    required this.onSelected,
  });

  String _label(OpenCodeModel model) {
    final String suffix = model.id == defaultId
        ? " · ${strings("default")}"
        : "";
    return "${model.name}$suffix";
  }

  @override
  Widget build(BuildContext context) {
    final bool known = models.any((model) => model.id == selected);
    final List<OpenCodeModel> entries = [
      if (!known) OpenCodeModel(id: selected, name: selected),
      ...models,
    ];

    return DropdownMenu<String>(
      key: ValueKey("$label:$selected"),
      label: Text(label),
      enabled: enabled,
      enableFilter: true,
      requestFocusOnTap: true,
      expandedInsets: EdgeInsets.zero,
      menuHeight: 360.0,
      initialSelection: selected,
      helperText: known
          ? (models
                    .firstWhere((model) => model.id == selected)
                    .supportsHighReasoning
                ? "$selected · ${strings("highReasoning")}"
                : selected)
          : strings("notInCatalog"),
      dropdownMenuEntries: [
        for (final OpenCodeModel model in entries)
          DropdownMenuEntry(value: model.id, label: _label(model)),
      ],
      onSelected: (id) {
        if (id != null && id != selected) onSelected(id);
      },
    );
  }
}
