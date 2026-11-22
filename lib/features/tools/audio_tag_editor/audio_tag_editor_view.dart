import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/audio_metadata_writer.dart';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/matched_draft_data.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_match_dialog.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/shared/layout/content_constraint.dart';
import 'package:teigi/theme/tokens.dart';

/// Status indicating disk synchronization and draft state of an audio track.
enum TrackSaveStatus {
  clean,
  modified,
  saving,
  saved,
  error,
}

/// Represents an imported audio track item in the Audio Tag Editor workspace.
class AudioTrackItem {
  final String id;
  final String path;
  final String fileName;
  AudioMetadata originalMetadata;
  AudioMetadata metadata;
  bool isExpanded;
  MatchedDraftData? draftData;
  TrackSaveStatus status;
  String? saveError;

  AudioTrackItem({
    required this.id,
    required this.path,
    required this.fileName,
    required this.metadata,
    AudioMetadata? originalMetadata,
    this.isExpanded = false,
    this.draftData,
    this.status = TrackSaveStatus.clean,
    this.saveError,
  }) : originalMetadata = originalMetadata ?? metadata;

  bool get isSaving => status == TrackSaveStatus.saving;

  bool get isDirty {
    if (isSaving) return false;
    if (metadata.hasMatchedDraft) return true;
    if (status == TrackSaveStatus.modified) return true;
    return metadata.title != originalMetadata.title ||
        metadata.artist != originalMetadata.artist ||
        metadata.album != originalMetadata.album ||
        metadata.albumArtist != originalMetadata.albumArtist ||
        metadata.year != originalMetadata.year ||
        metadata.trackNumber != originalMetadata.trackNumber ||
        metadata.lyrics != originalMetadata.lyrics ||
        metadata.hasCover != originalMetadata.hasCover ||
        !_bytesEqual(metadata.coverBytes, originalMetadata.coverBytes);
  }

  static bool _bytesEqual(Uint8List? a, Uint8List? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Dedicated responsive workspace for Audio Tag and Metadata Inspection, Manual Editing, and Batch Save.
class AudioTagEditorView extends ConsumerStatefulWidget {
  final AudioTagMatcher? matcher;

  const AudioTagEditorView({super.key, this.matcher});

  @override
  ConsumerState<AudioTagEditorView> createState() => AudioTagEditorViewState();
}

class AudioTagEditorViewState extends ConsumerState<AudioTagEditorView> {
  static const _supportedExts = {'mp3', 'flac', 'm4a', 'ogg', 'opus', 'oga'};

  final List<AudioTrackItem> _items = [];
  int _selectedIndex = 0;
  bool _isDragging = false;
  bool _isLoading = false;

  List<AudioTrackItem> get items => _items;

  AudioTrackItem? get selectedTrack =>
      (_items.isNotEmpty && _selectedIndex >= 0 && _selectedIndex < _items.length)
          ? _items[_selectedIndex]
          : null;

  int get dirtyCount => _items.where((t) => t.isDirty).length;
  bool get isAnySaving => _items.any((t) => t.isSaving);

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final size = TeigiBreakpoints.sizeOf(width);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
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
                        if (size == TeigiWindowSize.compact) ...[
                          IconButton(
                            tooltip: l10n.clearList,
                            icon: const Icon(Icons.clear_all_rounded, size: 20),
                            onPressed: _isLoading
                                ? null
                                : () => setState(() {
                                      _items.clear();
                                      _selectedIndex = 0;
                                    }),
                          ),
                          IconButton.filledTonal(
                            tooltip: l10n.saveAllChanges,
                            icon: const Icon(Icons.save_as_rounded, size: 20),
                            onPressed: (dirtyCount > 0 && !isAnySaving)
                                ? saveAllDirtyTracks
                                : null,
                          ),
                        ] else ...[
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
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: (dirtyCount > 0 && !isAnySaving)
                                ? saveAllDirtyTracks
                                : null,
                            icon: const Icon(Icons.save_as_rounded, size: 18),
                            label: Text(
                              dirtyCount > 0
                                  ? l10n.saveAllCount(dirtyCount)
                                  : l10n.saveAllChanges,
                            ),
                          ),
                        ],
                        const SizedBox(width: TeigiSpacing.xs),
                      ],
                      if (_items.isNotEmpty) ...[
                        const SizedBox(width: TeigiSpacing.xs),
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
    );
  }

  Widget _buildEmptyState(BuildContext context, ColorScheme scheme, L10n l10n) {
    return Center(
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
        child: Material(
          color: _isDragging
              ? scheme.primary.withValues(alpha: 0.08)
              : scheme.surfaceContainerLow,
          borderRadius: TeigiRadii.card,
          elevation: 0,
          child: InkWell(
            borderRadius: TeigiRadii.card,
            onTap: _isLoading ? null : _pickAudioFiles,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: TeigiRadii.card,
                border: Border.all(
                  color: _isDragging ? scheme.primary : scheme.borderSubtle,
                  width: 1.5,
                ),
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
                                  _buildTrackStatusChip(track, scheme, l10n, compact: true),
                                  const SizedBox(width: 4),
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

        // Right Column: Metadata Inspector & Editor Card
        Expanded(
          flex: 3,
          child: selectedTrack == null
              ? Center(
                  child: Text(
                    l10n.selectTrackToInspect,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              : Material(
                  color: scheme.surfaceContainerLow,
                  borderRadius: TeigiRadii.card,
                  child: Container(
                    padding: const EdgeInsets.all(TeigiSpacing.lg),
                    decoration: BoxDecoration(
                      borderRadius: TeigiRadii.card,
                      border: Border.all(color: scheme.borderSubtle, width: 1),
                    ),
                    child: SingleChildScrollView(
                      child: TrackMetadataEditor(
                        key: ValueKey(selectedTrack.id),
                        track: selectedTrack,
                        l10n: l10n,
                        onChanged: (newMeta) => updateTrackMetadata(selectedTrack, newMeta),
                        onPickCover: () => pickCoverForTrack(selectedTrack),
                        onRemoveCover: () => removeTrackCover(selectedTrack),
                        onClearLyrics: () => clearTrackLyrics(selectedTrack),
                        onRevert: () => revertTrack(selectedTrack),
                        onSave: () => saveTrack(selectedTrack),
                        onMatchOnline: () => _openMatchDialog(selectedTrack),
                      ),
                    ),
                  ),
                ),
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
                  _buildTrackStatusChip(track, scheme, l10n, compact: true),
                  const SizedBox(width: 4),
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
                  child: TrackMetadataEditor(
                    key: ValueKey(track.id),
                    track: track,
                    l10n: l10n,
                    onChanged: (newMeta) => updateTrackMetadata(track, newMeta),
                    onPickCover: () => pickCoverForTrack(track),
                    onRemoveCover: () => removeTrackCover(track),
                    onClearLyrics: () => clearTrackLyrics(track),
                    onRevert: () => revertTrack(track),
                    onSave: () => saveTrack(track),
                    onMatchOnline: () => _openMatchDialog(track),
                  ),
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

  Widget _buildTrackStatusChip(
    AudioTrackItem track,
    ColorScheme scheme,
    L10n l10n, {
    bool compact = false,
  }) {
    if (track.metadata.hasError) {
      return const SizedBox.shrink();
    }

    if (track.isSaving) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 4),
              Text(
                l10n.statusSaving,
                style: TextStyle(
                  color: scheme.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (track.status == TrackSaveStatus.error) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          l10n.statusError,
          style: TextStyle(
            color: scheme.onErrorContainer,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    if (track.isDirty) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.edit_note_rounded,
              size: 13,
              color: scheme.onTertiaryContainer,
            ),
            const SizedBox(width: 2),
            Text(
              l10n.statusModified,
              style: TextStyle(
                color: scheme.onTertiaryContainer,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (track.status == TrackSaveStatus.saved) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_rounded,
              size: 13,
              color: scheme.primary,
            ),
            const SizedBox(width: 2),
            Text(
              l10n.statusSaved,
              style: TextStyle(
                color: scheme.primary,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    if (!compact) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          l10n.statusClean,
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  void updateTrackMetadata(AudioTrackItem track, AudioMetadata newMeta) {
    setState(() {
      track.metadata = newMeta;
      if (track.isDirty) {
        track.status = TrackSaveStatus.modified;
      }
    });
  }

  void setTrackCover(AudioTrackItem track, Uint8List bytes, {String mime = 'image/png'}) {
    setState(() {
      track.metadata = track.metadata.copyWith(
        coverBytes: bytes,
        coverMime: mime,
      );
      track.status = TrackSaveStatus.modified;
    });
  }

  void removeTrackCover(AudioTrackItem track) {
    setState(() {
      track.metadata = track.metadata.copyWith(clearCover: true);
      track.status = TrackSaveStatus.modified;
    });
  }

  void clearTrackLyrics(AudioTrackItem track) {
    setState(() {
      track.metadata = track.metadata.copyWith(clearLyrics: true);
      track.status = TrackSaveStatus.modified;
    });
  }

  void revertTrack(AudioTrackItem track) {
    setState(() {
      track.metadata = track.originalMetadata;
      track.draftData = null;
      track.status = TrackSaveStatus.clean;
      track.saveError = null;
    });
  }

  Future<void> pickCoverForTrack(AudioTrackItem track) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (result.isNotEmpty && result.first.path != null) {
      final file = File(result.first.path!);
      final bytes = await file.readAsBytes();
      final ext = p.extension(file.path).toLowerCase();
      final mime = (ext == '.png')
          ? 'image/png'
          : (ext == '.webp' ? 'image/webp' : 'image/jpeg');
      if (mounted) {
        setTrackCover(track, bytes, mime: mime);
      }
    }
  }

  Future<bool> saveTrack(AudioTrackItem track) async {
    if (track.isSaving) return false;

    setState(() {
      track.status = TrackSaveStatus.saving;
      track.saveError = null;
    });

    try {
      final edit = AudioTagEdit.fromDraft(
        current: track.metadata,
        original: track.originalMetadata,
      );

      final savedMeta = await AudioMetadataWriter.writeTags(
        filePath: track.path,
        edit: edit,
      );

      if (mounted) {
        setState(() {
          track.originalMetadata = savedMeta;
          track.metadata = savedMeta;
          track.draftData = null;
          track.status = TrackSaveStatus.saved;
          track.saveError = null;
        });

        final l10n = ref.read(l10nProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.saveSuccessNotice),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          track.status = TrackSaveStatus.error;
          track.saveError = e.toString();
        });

        final l10n = ref.read(l10nProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l10n.saveFailedNotice}: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            duration: const Duration(seconds: 3),
          ),
        );
      }
      return false;
    }
  }

  Future<void> saveAllDirtyTracks() async {
    final dirtyTracks = _items.where((t) => t.isDirty && !t.isSaving).toList();
    if (dirtyTracks.isEmpty) return;

    setState(() {
      for (final track in dirtyTracks) {
        track.status = TrackSaveStatus.saving;
        track.saveError = null;
      }
    });

    final operations = dirtyTracks.map((track) {
      return (
        filePath: track.path,
        edit: AudioTagEdit.fromDraft(
          current: track.metadata,
          original: track.originalMetadata,
        ),
      );
    }).toList();

    try {
      final results = await AudioMetadataWriter.writeToFiles(operations);

      if (mounted) {
        setState(() {
          for (int i = 0; i < dirtyTracks.length; i++) {
            final track = dirtyTracks[i];
            final saved = results[i];
            track.originalMetadata = saved;
            track.metadata = saved;
            track.draftData = null;
            track.status = TrackSaveStatus.saved;
            track.saveError = null;
          }
        });

        final l10n = ref.read(l10nProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.batchSaveSuccessNotice(dirtyTracks.length)),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          for (final track in dirtyTracks) {
            track.status = TrackSaveStatus.error;
            track.saveError = e.toString();
          }
        });

        final l10n = ref.read(l10nProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l10n.saveFailedNotice}: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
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
            item.status = TrackSaveStatus.modified;
          }
        } else {
          track.metadata = result.selection.applyTo(
            track.metadata,
            result.candidate,
            resolvedCoverBytes: result.coverBytes,
          );
          track.draftData = track.metadata.matchedDraft;
          track.status = TrackSaveStatus.modified;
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
            status: meta.hasError ? TrackSaveStatus.error : TrackSaveStatus.clean,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }
}

/// Dedicated Inspector and Editing Widget for a single AudioTrackItem.
class TrackMetadataEditor extends StatefulWidget {
  final AudioTrackItem track;
  final L10n l10n;
  final ValueChanged<AudioMetadata> onChanged;
  final VoidCallback onPickCover;
  final VoidCallback onRemoveCover;
  final VoidCallback onClearLyrics;
  final VoidCallback onRevert;
  final VoidCallback onSave;
  final VoidCallback onMatchOnline;

  const TrackMetadataEditor({
    super.key,
    required this.track,
    required this.l10n,
    required this.onChanged,
    required this.onPickCover,
    required this.onRemoveCover,
    required this.onClearLyrics,
    required this.onRevert,
    required this.onSave,
    required this.onMatchOnline,
  });

  @override
  State<TrackMetadataEditor> createState() => _TrackMetadataEditorState();
}

class _TrackMetadataEditorState extends State<TrackMetadataEditor> {
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;
  late final TextEditingController _albumArtistController;
  late final TextEditingController _trackNumberController;
  late final TextEditingController _yearController;
  late final TextEditingController _lyricsController;

  @override
  void initState() {
    super.initState();
    final meta = widget.track.metadata;
    _titleController = TextEditingController(text: meta.title ?? '');
    _artistController = TextEditingController(text: meta.artist ?? '');
    _albumController = TextEditingController(text: meta.album ?? '');
    _albumArtistController = TextEditingController(text: meta.albumArtist ?? '');
    _trackNumberController = TextEditingController(text: meta.trackNumber ?? '');
    _yearController = TextEditingController(text: meta.year ?? '');
    _lyricsController = TextEditingController(text: meta.lyrics ?? '');
  }

  @override
  void didUpdateWidget(TrackMetadataEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id ||
        oldWidget.track.metadata != widget.track.metadata) {
      final meta = widget.track.metadata;
      if (_titleController.text != (meta.title ?? '')) {
        _titleController.text = meta.title ?? '';
      }
      if (_artistController.text != (meta.artist ?? '')) {
        _artistController.text = meta.artist ?? '';
      }
      if (_albumController.text != (meta.album ?? '')) {
        _albumController.text = meta.album ?? '';
      }
      if (_albumArtistController.text != (meta.albumArtist ?? '')) {
        _albumArtistController.text = meta.albumArtist ?? '';
      }
      if (_trackNumberController.text != (meta.trackNumber ?? '')) {
        _trackNumberController.text = meta.trackNumber ?? '';
      }
      if (_yearController.text != (meta.year ?? '')) {
        _yearController.text = meta.year ?? '';
      }
      if (_lyricsController.text != (meta.lyrics ?? '')) {
        _lyricsController.text = meta.lyrics ?? '';
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _albumArtistController.dispose();
    _trackNumberController.dispose();
    _yearController.dispose();
    _lyricsController.dispose();
    super.dispose();
  }

  void _notifyChange() {
    final current = widget.track.metadata;
    final updated = current.copyWith(
      title: _titleController.text,
      artist: _artistController.text,
      album: _albumController.text,
      albumArtist: _albumArtistController.text,
      trackNumber: _trackNumberController.text,
      year: _yearController.text,
      lyrics: _lyricsController.text,
    );
    widget.onChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = widget.l10n;
    final meta = widget.track.metadata;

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

        // Action Header Bar: Status badge, Revert, Match Online, Save Track
        Wrap(
          spacing: TeigiSpacing.sm,
          runSpacing: TeigiSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            _buildStatusBadge(widget.track, scheme, l10n),
            Wrap(
              spacing: TeigiSpacing.xs,
              runSpacing: TeigiSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.track.isDirty)
                  OutlinedButton.icon(
                    onPressed: widget.onRevert,
                    icon: const Icon(Icons.undo_rounded, size: 16),
                    label: Text(l10n.revertChanges),
                  ),
                OutlinedButton.icon(
                  onPressed: widget.onMatchOnline,
                  icon: const Icon(Icons.travel_explore_rounded, size: 16),
                  label: Text(l10n.matchOnline),
                ),
                FilledButton.icon(
                  onPressed: (widget.track.isDirty && !widget.track.isSaving)
                      ? widget.onSave
                      : null,
                  icon: const Icon(Icons.save_rounded, size: 16),
                  label: Text(l10n.saveTrack),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: TeigiSpacing.lg),

        // 1. Cover Art and Core Metadata Fields Editor
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 460;

            final coverWidget = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 140,
                  height: 140,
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
                            width: 140,
                            height: 140,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                _buildCoverEmptyPlaceholder(scheme, l10n),
                          ),
                        )
                      : _buildCoverEmptyPlaceholder(scheme, l10n),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 32),
                      ),
                      onPressed: widget.onPickCover,
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 15),
                      label: Text(l10n.replaceCover, style: const TextStyle(fontSize: 12)),
                    ),
                    if (meta.hasCover) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: l10n.removeCover,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(32, 32),
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: widget.onRemoveCover,
                        icon: Icon(Icons.delete_outline_rounded, size: 18, color: scheme.error),
                      ),
                    ],
                  ],
                ),
              ],
            );

            final fieldsWidget = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildField(
                  label: l10n.tagTitle,
                  controller: _titleController,
                  scheme: scheme,
                  isEmphasized: true,
                ),
                const SizedBox(height: TeigiSpacing.sm),
                _buildField(
                  label: l10n.tagArtist,
                  controller: _artistController,
                  scheme: scheme,
                ),
                const SizedBox(height: TeigiSpacing.sm),
                _buildField(
                  label: l10n.tagAlbum,
                  controller: _albumController,
                  scheme: scheme,
                ),
                const SizedBox(height: TeigiSpacing.sm),
                _buildField(
                  label: l10n.tagAlbumArtist,
                  controller: _albumArtistController,
                  scheme: scheme,
                ),
                const SizedBox(height: TeigiSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      flex: 1,
                      child: _buildField(
                        label: l10n.tagTrack,
                        controller: _trackNumberController,
                        scheme: scheme,
                      ),
                    ),
                    const SizedBox(width: TeigiSpacing.md),
                    Expanded(
                      flex: 1,
                      child: _buildField(
                        label: l10n.tagYear,
                        controller: _yearController,
                        scheme: scheme,
                      ),
                    ),
                  ],
                ),
              ],
            );

            if (isNarrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  coverWidget,
                  const SizedBox(height: TeigiSpacing.lg),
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
              _InfoTag(label: l10n.tagFilePath, value: widget.track.path),
            ],
          ),
        ),
        const SizedBox(height: TeigiSpacing.lg),

        // 3. Embedded Lyrics Section (Editable)
        Wrap(
          spacing: TeigiSpacing.xs,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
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
            if (_lyricsController.text.isNotEmpty)
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(0, 28),
                ),
                onPressed: () {
                  _lyricsController.clear();
                  widget.onClearLyrics();
                },
                icon: const Icon(Icons.clear_all_rounded, size: 16),
                label: Text(l10n.clearLyricsAction, style: const TextStyle(fontSize: 12)),
              ),
          ],
        ),
        const SizedBox(height: TeigiSpacing.xs),
        TextField(
          controller: _lyricsController,
          maxLines: 8,
          minLines: 4,
          keyboardType: TextInputType.multiline,
          onChanged: (_) => _notifyChange(),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                height: 1.5,
                fontFamily: 'NotoSans',
              ),
          decoration: InputDecoration(
            hintText: l10n.lyricsHint,
            filled: true,
            fillColor: scheme.surfaceContainerLowest,
            contentPadding: const EdgeInsets.all(TeigiSpacing.md),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: scheme.borderSubtle, width: 1),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: scheme.borderSubtle, width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: scheme.primary, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildField({
    required String label,
    required TextEditingController controller,
    required ColorScheme scheme,
    bool isEmphasized = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          onChanged: (_) => _notifyChange(),
          style: TextStyle(
            fontSize: isEmphasized ? 15 : 13,
            fontWeight: isEmphasized ? FontWeight.bold : FontWeight.normal,
            color: isEmphasized ? scheme.onSurface : null,
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: scheme.surfaceContainerLowest,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: scheme.borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: scheme.borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: scheme.primary, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(AudioTrackItem track, ColorScheme scheme, L10n l10n) {
    if (track.metadata.hasError) {
      return const SizedBox.shrink();
    }

    if (track.isSaving) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              l10n.statusSaving,
              style: TextStyle(
                color: scheme.primary,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    if (track.status == TrackSaveStatus.error) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 14, color: scheme.onErrorContainer),
            const SizedBox(width: 4),
            Text(
              l10n.statusError,
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    if (track.isDirty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit_note_rounded, size: 15, color: scheme.onTertiaryContainer),
            const SizedBox(width: 4),
            Text(
              l10n.statusModified,
              style: TextStyle(
                color: scheme.onTertiaryContainer,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (track.status == TrackSaveStatus.saved) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_rounded, size: 14, color: scheme.primary),
            const SizedBox(width: 4),
            Text(
              l10n.statusSaved,
              style: TextStyle(
                color: scheme.primary,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        l10n.statusClean,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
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

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    var i = (math.log(bytes) / math.log(1024)).floor();
    if (i >= suffixes.length) i = suffixes.length - 1;
    final num = bytes / math.pow(1024, i);
    return '${num.toStringAsFixed(i == 0 ? 0 : 1)} ${suffixes[i]}';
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
