import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_tag_editor_view.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/shared/layout/content_constraint.dart';
import 'package:teigi/theme/tokens.dart';

/// 工具箱页面：统一网格卡片流展示独立工具入口。
class ToolsPage extends ConsumerWidget {
  const ToolsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final width = MediaQuery.sizeOf(context).width;
    final size = TeigiBreakpoints.sizeOf(width);

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: ContentConstraint(
          padding: EdgeInsets.fromLTRB(
            size == TeigiWindowSize.compact ? TeigiSpacing.md : TeigiSpacing.page,
            TeigiSpacing.lg,
            size == TeigiWindowSize.compact ? TeigiSpacing.md : TeigiSpacing.page,
            TeigiSpacing.page,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.navTools,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: TeigiSpacing.lg),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final contentWidth = constraints.maxWidth;
                    final isCompact = contentWidth < TeigiBreakpoints.compact;

                    final cards = <Widget>[
                      _ToolCard(
                        icon: Icons.lock_open_rounded,
                        title: l10n.toolNcmTitle,
                        description: l10n.toolNcmDesc,
                        badge: l10n.audioTool,
                        onTap: () => context.go('/tools/ncm'),
                      ),
                      _ToolCard(
                        icon: Icons.label_rounded,
                        title: l10n.toolAudioTagTitle,
                        description: l10n.toolAudioTagDesc,
                        badge: l10n.audioTool,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const AudioTagEditorView(),
                            ),
                          );
                        },
                      ),
                    ];

                    if (isCompact) {
                      // Narrow screens keep a single-column card list.
                      return GridView.count(
                        crossAxisCount: 1,
                        mainAxisSpacing: TeigiSpacing.md,
                        crossAxisSpacing: TeigiSpacing.md,
                        childAspectRatio: 2.8,
                        children: cards,
                      );
                    }

                    // Medium/expanded: a compact two-column grid at the top-left
                    // so the two tool entries stay modest instead of stretching
                    // across the wide content band (R9.1 M3 window size classes).
                    return Align(
                      alignment: Alignment.topLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: GridView.count(
                          crossAxisCount: 2,
                          mainAxisSpacing: TeigiSpacing.md,
                          crossAxisSpacing: TeigiSpacing.md,
                          childAspectRatio: 2.2,
                          children: cards,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String? badge;
  final VoidCallback onTap;

  const _ToolCard({
    required this.icon,
    required this.title,
    required this.description,
    this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: TeigiRadii.card,
      elevation: 0,
      child: InkWell(
        borderRadius: TeigiRadii.card,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(TeigiSpacing.lg),
          decoration: BoxDecoration(
            borderRadius: TeigiRadii.card,
            border: Border.all(color: scheme.borderSubtle, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: TeigiRadii.medium,
                    ),
                    child: Icon(icon, color: scheme.onSecondaryContainer, size: 20),
                  ),
                  const SizedBox(width: TeigiSpacing.sm),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  if (badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: scheme.secondaryContainer,
                        borderRadius: TeigiRadii.badge,
                      ),
                      child: Text(
                        badge!,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.onSecondaryContainer,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: TeigiSpacing.sm),
              Expanded(
                child: Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
