import "package:auto_size_text/auto_size_text.dart";
import "package:flow/entity/profile.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox.dart";
import "package:flow/objectbox/objectbox.g.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/profile_picture.dart";
import "package:flow/widgets/home/privacy_toggler.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:moment_dart/moment_dart.dart";

/// Home header: today's date as an eyebrow above a personal greeting.
class GreetingsBar extends StatelessWidget {
  QueryBuilder<Profile> qb() => ObjectBox().box<Profile>().query();

  const GreetingsBar({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Profile?>(
      stream: qb()
          .watch(triggerImmediately: true)
          .map((event) => event.findFirst()),
      builder: (context, snapshot) {
        final Profile? profile = snapshot.data;

        return Row(
          children: [
            _AvatarRing(
              child: ProfilePicture(
                filePath: profile?.imagePath,
                size: 40.0,
                onTap: profile != null
                    ? () => context.push("/profile/${profile.id}")
                    : null,
              ),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Column(
                crossAxisAlignment: .start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    Moment.now().format("dddd, MMM D"),
                    style: context.textTheme.labelMedium?.semi(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  AutoSizeText(
                    "tabs.home.greetings".t(context, profile?.name ?? "..."),
                    style: context.textTheme.titleLarge,
                    maxLines: 1,
                    minFontSize: 14.0,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12.0),
            const PrivacyToggler(),
          ],
        );
      },
    );
  }
}

/// Draws a thin primary-tinted ring around the profile picture.
class _AvatarRing extends StatelessWidget {
  final Widget child;

  const _AvatarRing({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2.0),
      decoration: ShapeDecoration(
        shape: CircleBorder(
          side: BorderSide(
            color: context.colorScheme.primary.withAlpha(0x66),
            width: 1.5,
          ),
        ),
      ),
      child: child,
    );
  }
}
