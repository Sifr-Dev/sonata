/// Section header row used above Home rails and Library groups: a title
/// (plus optional subtitle) on the start side and an optional trailing
/// action on the end side. Spacing comes from `SonataTokens`.
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/theme/sonata_tokens.dart';

/// Title row for a content section.
///
/// Layout is directional (start/end padding, so it mirrors in RTL):
/// `title` in `titleLarge`, an optional muted `subtitle` underneath, and
/// either a custom [trailing] widget or — when [onAction] is given — a
/// `trailingLabel` text button / forward-arrow icon button.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailingLabel,
    this.onAction,
    this.trailing,
  });

  final String title;

  /// Optional muted line under [title].
  final String? subtitle;

  /// Label for the default action button; an icon-only button is used
  /// when this is null.
  final String? trailingLabel;

  /// Invoked by the default trailing action; ignored when [trailing]
  /// is provided.
  final VoidCallback? onAction;

  /// Custom trailing widget, replacing the default action button.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;

    final Widget? endAction;
    if (trailing != null) {
      endAction = trailing;
    } else if (onAction != null) {
      endAction = trailingLabel == null
          ? IconButton(
              tooltip: title,
              onPressed: onAction,
              icon: const Icon(Icons.arrow_forward_rounded),
            )
          : TextButton(onPressed: onAction, child: Text(trailingLabel!));
    } else {
      endAction = null;
    }

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.spacingMd,
        tokens.spacingLg,
        tokens.spacingXs,
        tokens.spacingSm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null) ...[
                  SizedBox(height: tokens.spacingXs / 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          ?endAction,
        ],
      ),
    );
  }
}
