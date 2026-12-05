import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:teigi/core/models/conversion_task.dart';
import 'package:teigi/core/models/format_preset.dart';
import 'package:teigi/core/models/media_file.dart';
import 'package:teigi/features/convert/media_import.dart';
import 'package:teigi/features/presets/presets_browser.dart';
import 'package:teigi/features/queue/queue_panel.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/providers/conversion_engine.dart';
import 'package:teigi/providers/ffmpeg_provider.dart';
import 'package:teigi/providers/queue_provider.dart';
import 'package:teigi/providers/recent_presets_provider.dart';
import 'package:teigi/providers/selection_provider.dart';
import 'package:teigi/shared/widgets/ffmpeg_status_banner.dart';
import 'package:teigi/theme/tokens.dart';

/// 转换工作台页面：桌面端顶部全宽添加区 + 下方左右双栏，移动端队列主体 + 底部工具栏。
class ConvertPage extends ConsumerStatefulWidget {
  const ConvertPage({super.key});

  static const _import = MediaImport();

  @override
  ConsumerState<ConvertPage> createState() => _ConvertPageState();

  static void addFiles(WidgetRef ref, List<MediaFile> files) {
    if (files.isEmpty) return;
    final pending = ref.read(pendingPresetProvider);
    ref.read(queueProvider.notifier).addFiles(files, preset: pending);
    if (pending != null) {
      ref.read(pendingPresetProvider.notifier).state = null;
    }
  }

  /// 启动转换：存在未指定目标格式的任务时先弹窗确认。
  ///
  /// 供转换页按钮与全局 Ctrl+Enter 快捷键共用，保证两条路径行为一致。
  static Future<bool> startConversion(BuildContext context, WidgetRef ref) async {
    final l10n = ref.read(l10nProvider);
    final missing = [
      for (final t in ref.read(queueProvider))
        if (t.status == TaskStatus.queued &&
            (t.targetFormat == null || t.targetFormat!.isEmpty))
          t,
    ].length;
    if (missing == 0) {
      ref.read(conversionEngineProvider).start();
      return true;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.startConversion),
        content: Text(l10n.missingOutput(missing)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'review'),
            child: Text(l10n.reviewMissing),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'ready'),
            child: Text(l10n.startReady),
          ),
        ],
      ),
    );
    if (choice == 'ready') {
      ref.read(conversionEngineProvider).start();
      return true;
    }
    return false;
  }
}

class _ConvertPageState extends ConsumerState<ConvertPage> {
  final ScrollController _leftScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _leftScrollController.dispose();
    super.dispose();
  }

  Future<void> _addFromPicker() async {
    final files = await ConvertPage._import.pickFiles();
    if (!mounted) return;
    ConvertPage.addFiles(ref, files);
  }

  void _onDropFiles(List<MediaFile> files) {
    ConvertPage.addFiles(ref, files);
  }

  void _onSelectPreset(FormatPreset preset) {
    final selected = ref.read(selectionProvider);
    final queuedTasks = ref
        .read(queueProvider)
        .where((t) => t.status == TaskStatus.queued)
        .map((t) => t.id)
        .toSet();

    if (selected.isNotEmpty) {
      ref.read(queueProvider.notifier).applyPresetTo(selected, preset);
    } else if (queuedTasks.isNotEmpty) {
      ref.read(queueProvider.notifier).applyPreset(preset);
    }

    ref.read(pendingPresetProvider.notifier).state = preset;
    ref.read(recentPresetsProvider.notifier).record(preset.id);

    final l10n = ref.read(l10nProvider);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.presetWillApply(preset.name)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showMobilePresetsSheet() {
    final l10n = ref.read(l10nProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(
          color: Theme.of(context).colorScheme.borderSubtle,
          width: 1,
        ),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.history_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l10n.allPresets,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.symmetric(
                  horizontal: TeigiSpacing.lg,
                  vertical: TeigiSpacing.md,
                ),
                children: [
                  PresetsBrowser(
                    scrollable: false,
                    onSelectPreset: (preset) {
                      _onSelectPreset(preset);
                      Navigator.of(ctx).pop();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ffmpegStatusProvider);
    final width = MediaQuery.sizeOf(context).width;
    final size = TeigiBreakpoints.sizeOf(width);
    final isCompact = size == TeigiWindowSize.compact;
    final selected = ref.watch(selectionProvider);
    final tasks = ref.watch(queueProvider);
    final queuedTasks = tasks.where((t) => t.status == TaskStatus.queued).toList();

    return PopScope(
      canPop: selected.isEmpty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          ref.read(selectionProvider.notifier).clear();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
            ref.read(selectionProvider.notifier).selectAll(queuedTasks.map((t) => t.id));
          },
          const SingleActivator(LogicalKeyboardKey.escape): () {
            ref.read(selectionProvider.notifier).clear();
          },
          const SingleActivator(LogicalKeyboardKey.delete): () {
            ref.read(queueProvider.notifier).removeTasks(ref.read(selectionProvider));
            ref.read(selectionProvider.notifier).clear();
          },
        },
        child: Focus(
          autofocus: true,
          child: RepaintBoundary(
            child: isCompact
                ? _MobileConvertLayout(
                    onAddFiles: _addFromPicker,
                    onOpenHistory: _showMobilePresetsSheet,
                    onStart: () => ConvertPage.startConversion(context, ref),
                  )
                : _DesktopConvertLayout(
                    size: size,
                    leftScrollController: _leftScrollController,
                    onAddFiles: _addFromPicker,
                    onDropFiles: _onDropFiles,
                    onSelectPreset: _onSelectPreset,
                    onStart: () => ConvertPage.startConversion(context, ref),
                  ),
          ),
        ),
      ),
    );
  }
}

/// 桌面端宽屏布局：顶部全宽添加/拖放区，下方左右两栏（预设格式 | 任务队列）。
class _DesktopConvertLayout extends StatelessWidget {
  final TeigiWindowSize size;
  final ScrollController leftScrollController;
  final VoidCallback onAddFiles;
  final ValueChanged<List<MediaFile>> onDropFiles;
  final ValueChanged<FormatPreset> onSelectPreset;
  final VoidCallback onStart;

  const _DesktopConvertLayout({
    required this.size,
    required this.leftScrollController,
    required this.onAddFiles,
    required this.onDropFiles,
    required this.onSelectPreset,
    required this.onStart,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 预设栏需要足够宽度以让 TeigiPresetsGrid 展开多列并铺满空间（R9.1）。
    final isExpanded = size == TeigiWindowSize.expanded;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 顶部全宽添加/拖放区，承载主操作（添加文件 + 开始转换）
        Padding(
          padding: const EdgeInsets.fromLTRB(
            TeigiSpacing.md,
            TeigiSpacing.md,
            TeigiSpacing.md,
            0,
          ),
          child: _DesktopAddZone(
            onAddFiles: onAddFiles,
            onDropFiles: onDropFiles,
            onStart: onStart,
          ),
        ),
        const SizedBox(height: TeigiSpacing.md),

        // 2. 下方左右两栏工作区：左 = 预设格式，右 = 任务队列
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: isExpanded ? 11 : 5,
                child: _DesktopLeftPanel(
                  scrollController: leftScrollController,
                  onSelectPreset: onSelectPreset,
                ),
              ),

              // 分割线
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: scheme.borderSubtle,
              ),

              Expanded(
                flex: isExpanded ? 10 : 5,
                child: _DesktopRightPanel(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DesktopLeftPanel extends ConsumerWidget {
  final ScrollController scrollController;
  final ValueChanged<FormatPreset> onSelectPreset;

  const _DesktopLeftPanel({
    required this.scrollController,
    required this.onSelectPreset,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(
              TeigiSpacing.md,
              TeigiSpacing.md,
              TeigiSpacing.sm,
              TeigiSpacing.lg,
            ),
            children: [
              const FfmpegStatusBanner(),
              const SizedBox(height: TeigiSpacing.lg),
              PresetsBrowser(
                scrollable: false,
                onSelectPreset: onSelectPreset,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DesktopRightPanel extends ConsumerWidget {
  const _DesktopRightPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(
        TeigiSpacing.md,
        TeigiSpacing.lg,
        TeigiSpacing.lg,
        TeigiSpacing.lg,
      ),
      child: QueuePanel(
        embedded: true,
        bottomPadding: 16,
      ),
    );
  }
}

/// 移动端竖屏布局：主体区域直接展示 Queue，底部以常规工具栏承载动作（非悬浮、不与内容重叠）。
class _MobileConvertLayout extends ConsumerWidget {
  final VoidCallback onAddFiles;
  final VoidCallback onOpenHistory;
  final VoidCallback onStart;

  const _MobileConvertLayout({
    required this.onAddFiles,
    required this.onOpenHistory,
    required this.onStart,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final scheme = Theme.of(context).colorScheme;
    final tasks = ref.watch(queueProvider);
    final running = ref.watch(conversionRunningProvider);
    final hasQueuedTasks = tasks.any((t) => t.status == TaskStatus.queued);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              TeigiSpacing.md,
              TeigiSpacing.md,
              TeigiSpacing.md,
              0,
            ),
            child: QueuePanel(
              embedded: true,
              bottomPadding: 16,
            ),
          ),
        ),
        Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
        // 底部常规工具栏：History / Add Files / Start，处于正常文档流，不与内容重叠。
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TeigiSpacing.md,
            vertical: TeigiSpacing.sm,
          ),
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: l10n.recentPresets,
                icon: const Icon(Icons.history_rounded),
                onPressed: onOpenHistory,
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: TeigiRadii.medium,
                  ),
                ),
                onPressed: onAddFiles,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(l10n.addFiles),
              ),
              const SizedBox(width: TeigiSpacing.sm),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: TeigiRadii.medium,
                  ),
                ),
                onPressed: running
                    ? null
                    : (hasQueuedTasks ? onStart : null),
                icon: Icon(
                  running
                      ? Icons.hourglass_top_rounded
                      : Icons.play_arrow_rounded,
                  size: 18,
                ),
                label: Text(
                  running ? l10n.converting : l10n.startConversion,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 桌面端顶部全宽添加/拖放区：承载主操作（添加文件 + 开始转换）。
///
/// 复用原 `_HeroWorkbench` 的拖放/悬停逻辑，但改为水平铺开的全宽工作区，
/// 位于工作区上方，提供桌面端自然的主操作位置。
class _DesktopAddZone extends ConsumerStatefulWidget {
  final VoidCallback onAddFiles;
  final ValueChanged<List<MediaFile>> onDropFiles;
  final VoidCallback onStart;

  const _DesktopAddZone({
    required this.onAddFiles,
    required this.onDropFiles,
    required this.onStart,
  });

  @override
  ConsumerState<_DesktopAddZone> createState() => _DesktopAddZoneState();
}

class _DesktopAddZoneState extends ConsumerState<_DesktopAddZone> {
  bool _isHovered = false;
  bool _isDragging = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = ref.watch(l10nProvider);
    final tasks = ref.watch(queueProvider);
    final running = ref.watch(conversionRunningProvider);
    final hasQueuedTasks = tasks.any((t) => t.status == TaskStatus.queued);

    final isHighlighted = _isHovered || _isDragging;
    final bg = isHighlighted ? scheme.surfaceContainer : scheme.surfaceContainerLow;
    final borderColor = isHighlighted ? scheme.borderGlow : scheme.borderSubtle;

    return RepaintBoundary(
      child: DropTarget(
        onDragEntered: (_) => setState(() => _isDragging = true),
        onDragExited: (_) => setState(() => _isDragging = false),
        onDragDone: (details) async {
          setState(() => _isDragging = false);
          final files = await ConvertPage._import.fromDropped(details.files);
          if (!context.mounted || files.isEmpty) return;
          widget.onDropFiles(files);
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: widget.onAddFiles,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
              width: double.infinity,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: TeigiRadii.cardLarge,
                border: Border.all(
                  color: borderColor,
                  width: 1.5,
                ),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: TeigiSpacing.xl,
                vertical: TeigiSpacing.lg,
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: TeigiRadii.card,
                      border: Border.all(
                        color: scheme.borderSubtle,
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      Icons.file_upload_outlined,
                      size: 28,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                  const SizedBox(width: TeigiSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.convertSubtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.dropToStart,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: TeigiSpacing.lg),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: TeigiRadii.medium,
                      ),
                    ),
                    onPressed: widget.onAddFiles,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(l10n.addFiles),
                  ),
                  const SizedBox(width: TeigiSpacing.sm),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: TeigiRadii.medium,
                      ),
                    ),
                    onPressed: running
                        ? null
                        : (hasQueuedTasks ? widget.onStart : null),
                    icon: Icon(
                      running
                          ? Icons.hourglass_top_rounded
                          : Icons.play_arrow_rounded,
                      size: 18,
                    ),
                    label: Text(
                      running ? l10n.converting : l10n.startConversion,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
