import 'dart:io';
import 'dart:math' as math;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/matched_draft_data.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_match_dialog.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/shared/layout/content_constraint.dart';
import 'package:teigi/theme/tokens.dart';

/// Represents an imported audio track item in the Audio Tag Editor workspace.
class AudioTrackItem {
  final String id;
  final String path;
  final String fileName;
  AudioMetadata metadata;
  bool isExpanded;
  MatchedDraftData? draftData;

  AudioTrackItem({
    required this.id,
    required this.path,
    required this.fileName,
    required this.metadata,
    this.isExpanded = false,
    this.draftData,
  });
}

/// Dedicated responsive workspace for Audio Tag and Metadata Inspection.
class AudioTagEditorView extends ConsumerStatefulWidget {
  final AudioTagMatcher? matcher;

  const AudioTagEditorView({super.key, this.matcher});

  @override
  ConsumerState<AudioTagEditorView> createState() => _AudioTagEditorViewState();
}

class _AudioTagEditorViewState extends ConsumerState<AudioTagEditorView> {
  static const _supportedExts = {'mp3', 'flac', 'm4a', 'ogg', 'opus', 'oga'};

  final List<AudioTrackItem> _items = [];
  int _selectedIndex = 0;
  bool _isDragging = false;
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final size = TeigiBreakpoints.sizeOf(width);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: DropTarget(
          onDragEntered: (_) => setState(() => _isDragging = true),
          onDragExited: (_) => setState(() => _isDragging = false),
          onDragDone: (details) async {
            setState(() => _isDragging = false);
            final paths = <String>[];
            for (final f in details.files) {
              final type = FileSystemEntity.typeSync(f.path);
              if (type == FileSystemEntityType.directory) {
                final dir = Directory(f.path);
                if (dir.existsSync()) {
                  final dirFiles = dir.listSync(recursive: true);
                  for (final item in dirFiles) {
                    if (item is File) {
                      final ext = p
                          .extension(item.path)
                          .replaceFirst('.', '')
                          .toLowerCase();
                      if (_supportedExts.contains(ext)) {
                        paths.add(item.path);
                      }
                    }
                  }
                }
              } else if (type == FileSystemEntityType.file) {
                final ext = p
                    .extension(f.path)
                    .replaceFirst('.', '')
                    .toLowerCase();
                if (_supportedExts.contains(ext)) {
                  paths.add(f.path);
                }
              }
            }
            if (paths.isNotEmpty) {
              await _importPaths(paths);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: _isDragging
                  ? scheme.primary.withValues(alpha: 0.06)
                  : Colors.transparent,
            ),
            child: ContentConstraint(
              padding: EdgeInsets.fromLTRB(
                size == TeigiWindowSize.compact
                    ? TeigiSpacing.md
                    : TeigiSpacing.page,
                TeigiSpacing.lg,
                size == TeigiWindowSize.compact
                    ? TeigiSpacing.md
                    : TeigiSpacing.page,
                TeigiSpacing.page,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Header bar
                  Row(
                    children: [
                      IconButton.filledTonal(
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        onPressed: () {
                          if (Navigator.of(context).canPop()) {
                            Navigator.of(context).pop();
                          }
                        },
                      ),
                      const SizedBox(width: TeigiSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.toolAudioTagTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            Text(
                              l10n.toolAudioTagDesc,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      if (_items.isNotEmpty) ...[
                        if (size == TeigiWindowSize.compact)
                          IconButton(
                            tooltip: l10n.clearList,
                            icon: const Icon(Icons.clear_all_rounded, size: 20),
                            onPressed: _isLoading
                                ? null
                                : () => setState(() {
                                    _items.clear();
                                    _selectedIndex = 0;
                                  }),
                          )
                        else
                          TextButton.icon(
                            onPressed: _isLoading
                                ? null
                                : () => setState(() {
                                    _items.clear();
                                    _selectedIndex = 0;
                                  }),
                            icon: const Icon(Icons.clear_all_rounded, size: 18),
                            label: Text(l10n.clearList),
                          ),
                        const SizedBox(width: TeigiSpacing.xs),
                      ],
                      if (size == TeigiWindowSize.compact)
                        IconButton.filled(
                          tooltip: l10n.addAudioFiles,
                          onPressed: _isLoading ? null : _pickAudioFiles,
                          icon: const Icon(Icons.add_rounded, size: 20),
                        )
                      else
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: _isLoading ? null : _pickAudioFiles,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(l10n.addAudioFiles),
                        ),
                    ],
                  ),
                  if (_isLoading) ...[
                    const SizedBox(height: TeigiSpacing.sm),
                    const LinearProgressIndicator(minHeight: 3),
                  ],
                  const SizedBox(height: TeigiSpacing.md),

                  // 2. Main Workspace Body
                  Expanded(
                    child: _items.isEmpty
                        ? _buildEmptyState(context, scheme, l10n)
                        : (width >= 800
                              ? _buildWideWorkspace(context, scheme, l10n)
                              : _buildNarrowWorkspace(context, scheme, l10n)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, ColorScheme scheme, L10n l10n) {
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: TeigiRadii.card,
      elevation: 0,
      child: InkWell(
        borderRadius: TeigiRadii.card,
        onTap: _isLoading ? null : _pickAudioFiles,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: TeigiRadii.card,
            border: Border.all(color: scheme.borderSubtle, width: 1.5),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: TeigiSpacing.xl,
              vertical: TeigiSpacing.xl,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    Icons.label_rounded,
                    color: scheme.primary,
                    size: 32,
                  ),
                ),
                const SizedBox(height: TeigiSpacing.lg),
                Text(
                  l10n.addAudioFiles,
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: TeigiSpacing.xs),
                Text(
                  l10n.dropAudioHint,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: TeigiSpacing.lg),
                FilledButton.icon(
                  onPressed: _isLoading ? null : _pickAudioFiles,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: Text(l10n.addAudioFiles),
                ),
                const SizedBox(height: TeigiSpacing.md),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'MP3 · FLAC · M4A · OGG',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWideWorkspace(
    BuildContext context,
    ColorScheme scheme,
    L10n l10n,
  ) {
    if (_selectedIndex >= _items.length) {
      _selectedIndex = 0;
    }
    final selectedTrack = _items.isNotEmpty ? _items[_selectedIndex] : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Left Column: Scrollable Track List
        Expanded(
          flex: 2,
          child: Material(
            color: scheme.surfaceContainerLow,
            borderRadius: TeigiRadii.card,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: TeigiRadii.card,
                border: Border.all(color: scheme.borderSubtle, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      TeigiSpacing.lg,
                      TeigiSpacing.md,
                      TeigiSpacing.lg,
                      TeigiSpacing.sm,
                    ),
                    child: Text(
                      l10n.audioFileCount(_items.length),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.all(TeigiSpacing.sm),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final track = _items[index];
                        final isSelected = index == _selectedIndex;

                        return Material(
                          color: isSelected
                              ? scheme.primaryContainer.withValues(alpha: 0.35)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => setState(() => _selectedIndex = index),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  _buildMiniThumbnail(track, scheme),
                                  const SizedBox(width: TeigiSpacing.sm),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          track.metadata.title?.isNotEmpty ==
                                                  true
                                              ? track.metadata.title!
                                              : track.fileName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                fontWeight: isSelected
                                                    ? FontWeight.bold
                                                    : FontWeight.w600,
                                              ),
                                        ),
                                        Text(
                                          track.metadata.artist?.isNotEmpty ==
                                                  true
                                              ? track.metadata.artist!
                                              : track.metadata.format
                                                    .toUpperCase(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: TeigiSpacing.xs),
                                  _buildFormatChip(track, scheme),
                                ],
                              ),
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
        ),
        const SizedBox(width: TeigiSpacing.md),

        // Right Column: Metadata Inspector Card
        Expanded(
          flex: 3,
          child: selectedTrack == null
              ? Center(
                  child: Text(
                    l10n.selectTrackToInspect,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              : _buildInspectorDetails(context, selectedTrack, scheme, l10n),
        ),
      ],
    );
  }

  Widget _buildNarrowWorkspace(
    BuildContext context,
    ColorScheme scheme,
    L10n l10n,
  ) {
    return ListView.separated(
      itemCount: _items.length,
      separatorBuilder: (_, _) => const SizedBox(height: TeigiSpacing.md),
      itemBuilder: (context, index) {
        final track = _items[index];

        return Material(
          color: scheme.surfaceContainerLow,
          borderRadius: TeigiRadii.card,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: TeigiRadii.card,
              border: Border.all(color: scheme.borderSubtle, width: 1),
            ),
            child: ExpansionTile(
              initiallyExpanded: track.isExpanded || index == 0,
              onExpansionChanged: (expanded) {
                setState(() => track.isExpanded = expanded);
              },
              leading: _buildMiniThumbnail(track, scheme),
              title: Text(
                track.metadata.title?.isNotEmpty == true
                    ? track.metadata.title!
                    : track.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                track.metadata.artist?.isNotEmpty == true
                    ? track.metadata.artist!
                    : track.metadata.format.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildFormatChip(track, scheme),
                  const SizedBox(width: 4),
                  Icon(
                    track.isExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.all(TeigiSpacing.md),
                  child: _buildInspectorContent(context, track, scheme, l10n),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMiniThumbnail(AudioTrackItem track, ColorScheme scheme) {
    if (track.metadata.hasCover) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          track.metadata.coverBytes!,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildPlaceholderMiniThumbnail(scheme),
        ),
      );
    }
    return _buildPlaceholderMiniThumbnail(scheme);
  }

  Widget _buildPlaceholderMiniThumbnail(ColorScheme scheme) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(Icons.music_note_rounded, size: 20, color: scheme.primary),
    );
  }

  Widget _buildFormatChip(AudioTrackItem track, ColorScheme scheme) {
    final hasErr = track.metadata.hasError;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: hasErr
            ? scheme.errorContainer
            : scheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        hasErr ? 'ERR' : track.metadata.format.toUpperCase(),
        style: TextStyle(
          color: hasErr ? scheme.onErrorContainer : scheme.onSecondaryContainer,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildInspectorDetails(
    BuildContext context,
    AudioTrackItem track,
    ColorScheme scheme,
    L10n l10n,
  ) {
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: TeigiRadii.card,
      child: Container(
        padding: const EdgeInsets.all(TeigiSpacing.lg),
        decoration: BoxDecoration(
          borderRadius: TeigiRadii.card,
          border: Border.all(color: scheme.borderSubtle, width: 1),
        ),
        child: SingleChildScrollView(
          child: _buildInspectorContent(context, track, scheme, l10n),
        ),
      ),
    );
  }

  Widget _buildInspectorContent(
    BuildContext context,
    AudioTrackItem track,
    ColorScheme scheme,
    L10n l10n,
  ) {
    final meta = track.metadata;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (meta.hasError) ...[
          Container(
            padding: const EdgeInsets.all(TeigiSpacing.sm),
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  color: scheme.onErrorContainer,
                  size: 20,
                ),
                const SizedBox(width: TeigiSpacing.sm),
                Expanded(
                  child: Text(
                    meta.error ?? l10n.metadataReadError,
                    style: TextStyle(
                      color: scheme.onErrorContainer,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: TeigiSpacing.md),
        ],

        // Draft Matched Provenance Banner (if active)
        if (meta.hasMatchedDraft) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.primary.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 16,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.draftMatchedBadge,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: scheme.primary,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        meta.matchedDraft!.sourceProvider,
                        style: TextStyle(
                          fontSize: 10,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  meta.matchedDraft!.obligationsNotice,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.draftNoticeBanner,
                  style: TextStyle(fontSize: 10, color: scheme.primary),
                ),
              ],
            ),
          ),
          const SizedBox(height: TeigiSpacing.md),
        ],

        // Action Header Bar with Match Online Button
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            onPressed: () => _openMatchDialog(track),
            icon: const Icon(Icons.travel_explore_rounded, size: 16),
            label: Text(l10n.matchOnline),
          ),
        ),
        const SizedBox(height: TeigiSpacing.md),

        // 1. Cover Art and Core Metadata Fields
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 380;

            final coverWidget = Container(
              width: isNarrow ? 120 : 140,
              height: isNarrow ? 120 : 140,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.borderSubtle, width: 1),
              ),
              child: meta.hasCover
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.memory(
                        meta.coverBytes!,
                        width: isNarrow ? 120 : 140,
                        height: isNarrow ? 120 : 140,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            _buildCoverEmptyPlaceholder(scheme, l10n),
                      ),
                    )
                  : _buildCoverEmptyPlaceholder(scheme, l10n),
            );

            final fieldsWidget = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MetadataFieldRow(
                  label: l10n.tagTitle,
                  value: meta.title ?? l10n.unspecified,
                  isEmphasized: true,
                ),
                const SizedBox(height: TeigiSpacing.xs),
                _MetadataFieldRow(
                  label: l10n.tagArtist,
                  value: meta.artist ?? l10n.unspecified,
                ),
                const SizedBox(height: TeigiSpacing.xs),
                _MetadataFieldRow(
                  label: l10n.tagAlbum,
                  value: meta.album ?? l10n.unspecified,
                ),
                const SizedBox(height: TeigiSpacing.xs),
                _MetadataFieldRow(
                  label: l10n.tagTrack,
                  value: meta.trackNumber ?? l10n.unspecified,
                ),
                if (meta.year?.isNotEmpty == true) ...[
                  const SizedBox(height: TeigiSpacing.xs),
                  _MetadataFieldRow(label: l10n.tagYear, value: meta.year!),
                ],
              ],
            );

            if (isNarrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: coverWidget),
                  const SizedBox(height: TeigiSpacing.md),
                  fieldsWidget,
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                coverWidget,
                const SizedBox(width: TeigiSpacing.lg),
                Expanded(child: fieldsWidget),
              ],
            );
          },
        ),
        const SizedBox(height: TeigiSpacing.lg),

        // 2. Technical File Info Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.borderSubtle, width: 1),
          ),
          child: Wrap(
            spacing: TeigiSpacing.lg,
            runSpacing: 6,
            children: [
              _InfoTag(label: l10n.tagFormat, value: meta.format.toUpperCase()),
              _InfoTag(
                label: l10n.tagFileSize,
                value: _formatBytes(meta.fileSize),
              ),
              _InfoTag(label: l10n.tagFilePath, value: track.path),
            ],
          ),
        ),
        const SizedBox(height: TeigiSpacing.lg),

        // 3. Embedded Lyrics Section
        Row(
          children: [
            Icon(Icons.lyrics_outlined, size: 20, color: scheme.primary),
            const SizedBox(width: TeigiSpacing.xs),
            Text(
              l10n.tagLyrics,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: TeigiSpacing.xs),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 100, maxHeight: 240),
          padding: const EdgeInsets.all(TeigiSpacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.borderSubtle, width: 1),
          ),
          child: meta.hasLyrics
              ? SingleChildScrollView(
                  child: SelectableText(
                    meta.lyrics!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      height: 1.5,
                      fontFamily: 'NotoSans',
                    ),
                  ),
                )
              : Center(
                  child: Text(
                    l10n.noEmbeddedLyrics,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                      fontStyle: FontStyle.italic,
                      fontSize: 13,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCoverEmptyPlaceholder(ColorScheme scheme, L10n l10n) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.album_rounded,
          size: 44,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.noEmbeddedCover,
          style: TextStyle(
            fontSize: 12,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Future<void> _openMatchDialog(AudioTrackItem track) async {
    final result = await AudioMatchDialog.show(
      context,
      currentMetadata: track.metadata,
      fileName: track.fileName,
      totalTracksCount: _items.length,
      matcher: widget.matcher,
    );

    if (result != null && mounted) {
      setState(() {
        if (result.applyToAll) {
          for (final item in _items) {
            item.metadata = result.selection.applyTo(
              item.metadata,
              result.candidate,
              resolvedCoverBytes: result.coverBytes,
            );
            item.draftData = item.metadata.matchedDraft;
          }
        } else {
          track.metadata = result.selection.applyTo(
            track.metadata,
            result.candidate,
            resolvedCoverBytes: result.coverBytes,
          );
          track.draftData = track.metadata.matchedDraft;
        }
      });

      final l10n = ref.read(l10nProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.applyToAll
                ? l10n.appliedToNTracks(_items.length)
                : l10n.appliedToTrack,
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _pickAudioFiles() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp3', 'flac', 'm4a', 'ogg'],
    );
    if (result.isNotEmpty) {
      final valid = [
        for (final p in result)
          if (p.path != null) p.path!,
      ];
      await _importPaths(valid);
    }
  }

  /// Imports a list of audio file paths into the workspace.
  Future<void> importPaths(List<String> paths) => _importPaths(paths);

  List<AudioTrackItem> get items => _items;

  AudioTrackItem? get selectedTrack =>
      (_items.isNotEmpty &&
          _selectedIndex >= 0 &&
          _selectedIndex < _items.length)
      ? _items[_selectedIndex]
      : null;

  Future<void> _importPaths(List<String> paths) async {
    final existingPaths = _items.map((i) => i.path).toSet();
    final newPaths = paths.where((p) => !existingPaths.contains(p)).toList();
    if (newPaths.isEmpty) return;

    setState(() => _isLoading = true);

    try {
      final metadatas = await AudioMetadataReader.readFromFiles(newPaths);
      for (int i = 0; i < newPaths.length; i++) {
        final path = newPaths[i];
        final meta = metadatas[i];
        _items.add(
          AudioTrackItem(
            id: '${DateTime.now().microsecondsSinceEpoch}_$i',
            path: path,
            fileName: p.basename(path),
            metadata: meta,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    var i = (math.log(bytes) / math.log(1024)).floor();
    if (i >= suffixes.length) i = suffixes.length - 1;
    final num = bytes / math.pow(1024, i);
    return '${num.toStringAsFixed(i == 0 ? 0 : 1)} ${suffixes[i]}';
  }
}

class _MetadataFieldRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isEmphasized;

  const _MetadataFieldRow({
    required this.label,
    required this.value,
    this.isEmphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(
          width: 80,
          child: Text(
            label,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: TextStyle(
              fontSize: isEmphasized ? 15 : 13,
              fontWeight: isEmphasized ? FontWeight.bold : FontWeight.normal,
              color: isEmphasized ? scheme.onSurface : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _InfoTag extends StatelessWidget {
  final String label;
  final String value;

  const _InfoTag({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          TextSpan(
            text: value,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
