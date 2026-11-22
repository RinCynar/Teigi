import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/core/domain/media_type.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/audio_metadata_writer.dart';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/conversion_metadata_preserver.dart';
import 'package:teigi/core/ffmpeg/engine/desktop_ffmpeg_engine.dart';
import 'package:teigi/core/ffmpeg/engine/ffmpeg_engine.dart';
import 'package:teigi/core/ffmpeg/ffmpeg_command_builder.dart';
import 'package:teigi/core/ffmpeg/ffmpeg_detector.dart';
import 'package:teigi/core/ffmpeg/ffprobe.dart';
import 'package:teigi/core/ffmpeg/progress_parser.dart';
import 'package:teigi/core/models/conversion_options.dart';
import 'package:teigi/core/models/conversion_task.dart';
import 'package:teigi/core/models/media_file.dart';
import 'package:teigi/core/models/app_settings.dart';
import 'package:teigi/providers/conversion_engine.dart';
import 'package:teigi/providers/ffmpeg_provider.dart';
import 'package:teigi/providers/queue_provider.dart';
import 'package:teigi/providers/settings_provider.dart';

void main() {
  late String ffmpegPath;
  late String ffprobePath;
  Directory? tempDir;
  late File videoSource;
  late File audioSource;

  setUpAll(() async {
    ffmpegPath = await _findExecutable('ffmpeg');
    if (ffmpegPath.isEmpty) return;
    ffprobePath = p.join(
      p.dirname(ffmpegPath),
      Platform.isWindows ? 'ffprobe.exe' : 'ffprobe',
    );
    if (!File(ffprobePath).existsSync()) {
      ffmpegPath = '';
      return;
    }

    tempDir = await Directory.systemTemp.createTemp('teigi_ffmpeg_acceptance_');
    videoSource = File(p.join(tempDir!.path, 'source.mp4'));
    audioSource = File(p.join(tempDir!.path, 'source.wav'));

    final encoders = await Process.run(ffmpegPath, ['-encoders']);
    final encoderText = (encoders.stdout as String).toLowerCase();
    if (!encoderText.contains('mpeg4') || !encoderText.contains('aac')) {
      ffmpegPath = '';
      return;
    }

    final video = await Process.run(ffmpegPath, [
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-f',
      'lavfi',
      '-i',
      'testsrc=size=128x128:rate=10',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=44100',
      '-t',
      '1',
      '-c:v',
      'mpeg4',
      '-c:a',
      'aac',
      videoSource.path,
    ]);
    final audio = await Process.run(ffmpegPath, [
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=44100',
      '-t',
      '1',
      '-c:a',
      'pcm_s16le',
      audioSource.path,
    ]);
    if (video.exitCode != 0 || audio.exitCode != 0) {
      ffmpegPath = '';
    }
  });

  tearDownAll(() async {
    if (tempDir != null && tempDir!.existsSync()) {
      await tempDir!.delete(recursive: true);
    }
  });

  test(
    'custom / bundled / systemPath 视频与音频转换验收',
    () async {
      if (ffmpegPath.isEmpty) return;

      await _runVideoAndAudio(
        tempDir: tempDir!,
        ffprobePath: ffprobePath,
        videoSource: videoSource,
        audioSource: audioSource,
        label: 'custom',
        expectedSource: FfmpegEngineSource.custom,
        detector: FfmpegDetector(),
        customExecutablePath: ffmpegPath,
      );
      await _runVideoAndAudio(
        tempDir: tempDir!,
        ffprobePath: ffprobePath,
        videoSource: videoSource,
        audioSource: audioSource,
        label: 'bundled',
        expectedSource: FfmpegEngineSource.bundled,
        detector: FfmpegDetector(
          bundledPathResolver: () async => ffmpegPath,
          pathResolver: () async => null,
        ),
      );
      await _runVideoAndAudio(
        tempDir: tempDir!,
        ffprobePath: ffprobePath,
        videoSource: videoSource,
        audioSource: audioSource,
        label: 'systemPath',
        expectedSource: FfmpegEngineSource.systemPath,
        detector: FfmpegDetector(bundledPathResolver: () async => null),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'audio conversions retain supported source metadata and cover',
    () async {
      if (ffmpegPath.isEmpty) return;
      final source = File('test/fixtures/audio_tags/sample.flac');
      final coverBytes = await File(
        'test/fixtures/audio_tags/cover.png',
      ).readAsBytes();
      final taggedSource = File(p.join(tempDir!.path, 'tagged-source.flac'));
      final sourceBytes = await source.readAsBytes();
      await taggedSource.writeAsBytes(sourceBytes);
      await AudioMetadataWriter.writeTags(
        filePath: taggedSource.path,
        edit: const AudioTagEdit(
          title: 'Conversion title',
          artist: 'Conversion artist',
          album: 'Conversion album',
          albumArtist: 'Conversion album artist',
          trackNumber: '7/12',
          year: '2024',
          lyrics: '[00:00.00]Conversion lyrics',
        ).copyWith(coverBytes: coverBytes, coverMime: 'image/png'),
      );
      final inputHash = await taggedSource.readAsBytes();
      final engine = DesktopFfmpegEngine();
      expect(
        (await engine.detect(customExecutablePath: ffmpegPath)).isReady,
        isTrue,
      );

      const targets = <(String, String)>[
        ('mp3', 'libmp3lame'),
        ('flac', 'flac'),
        ('m4a', 'aac'),
        ('ogg', 'libvorbis'),
      ];
      for (final (extension, encoder) in targets) {
        final task = ConversionTask(
          id: 'metadata-$extension',
          source: MediaFile(path: taggedSource.path),
          targetFormat: extension,
          options: ConversionOptions(
            audioEncoder: encoder,
            threads: 1,
            outputDirectory: tempDir!.path,
            fileNameTemplate: 'converted_{name}.{ext}',
            overwritePolicy: OverwritePolicy.overwrite,
          ),
        );
        final command = const FfmpegCommandBuilder().build(task);
        final converted = await engine.run(command).result;
        expect(
          converted.isSuccess,
          isTrue,
          reason:
              '$extension: ${converted.error}\n${converted.stderr}\n${command.preview}',
        );
        expect(
          await ConversionMetadataPreserver.preserve(
            sourcePath: taggedSource.path,
            outputPath: command.outputPath,
          ),
          ConversionMetadataResult.copied,
        );
        final readback = await AudioMetadataReader.readFromFile(
          command.outputPath,
        );
        expect(readback.hasError, isFalse, reason: extension);
        expect(readback.title, 'Conversion title', reason: extension);
        expect(readback.artist, 'Conversion artist', reason: extension);
        expect(readback.album, 'Conversion album', reason: extension);
        expect(
          readback.albumArtist,
          'Conversion album artist',
          reason: extension,
        );
        expect(readback.trackNumber, '7/12', reason: extension);
        expect(readback.year, '2024', reason: extension);
        expect(
          readback.lyrics,
          '[00:00.00]Conversion lyrics',
          reason: extension,
        );
        expect(readback.coverBytes, coverBytes);
        await _expectPlayableAudio(ffmpegPath, ffprobePath, command.outputPath);
      }

      final wavTask = ConversionTask(
        id: 'metadata-wav',
        source: MediaFile(path: taggedSource.path),
        targetFormat: 'wav',
        options: ConversionOptions(
          audioEncoder: 'pcm_s16le',
          threads: 1,
          outputDirectory: tempDir!.path,
          overwritePolicy: OverwritePolicy.overwrite,
        ),
      );
      final wavCommand = const FfmpegCommandBuilder().build(wavTask);
      expect((await engine.run(wavCommand).result).isSuccess, isTrue);
      expect(
        await ConversionMetadataPreserver.preserve(
          sourcePath: taggedSource.path,
          outputPath: wavCommand.outputPath,
        ),
        ConversionMetadataResult.unsupported,
      );
      final wavProbe = await _probeJson(ffprobePath, wavCommand.outputPath);
      final wavTags =
          (wavProbe['format'] as Map<String, dynamic>)['tags']
              as Map<String, dynamic>;
      expect(wavTags['title'], 'Conversion title');
      expect(wavTags['artist'], 'Conversion artist');
      expect(wavTags['album'], 'Conversion album');
      await _expectPlayableAudio(
        ffmpegPath,
        ffprobePath,
        wavCommand.outputPath,
      );

      final wavRichTask = ConversionTask(
        id: 'wav-to-m4a',
        source: MediaFile(path: wavCommand.outputPath),
        targetFormat: 'm4a',
        options: ConversionOptions(
          audioEncoder: 'aac',
          threads: 1,
          outputDirectory: tempDir!.path,
          fileNameTemplate: 'wav-rich.{ext}',
          overwritePolicy: OverwritePolicy.overwrite,
        ),
      );
      final wavRichCommand = const FfmpegCommandBuilder().build(wavRichTask);
      expect((await engine.run(wavRichCommand).result).isSuccess, isTrue);
      final richProbe = await _probeJson(
        ffprobePath,
        wavRichCommand.outputPath,
      );
      final richTags =
          (richProbe['format'] as Map<String, dynamic>)['tags']
              as Map<String, dynamic>;
      expect(richTags['title'], 'Conversion title');
      expect(richTags['artist'], 'Conversion artist');
      expect(richTags['album'], 'Conversion album');
      expect(
        await ConversionMetadataPreserver.preserve(
          sourcePath: wavCommand.outputPath,
          outputPath: wavRichCommand.outputPath,
        ),
        ConversionMetadataResult.unsupported,
      );
      await _expectPlayableAudio(
        ffmpegPath,
        ffprobePath,
        wavRichCommand.outputPath,
      );
      expect(
        await taggedSource.readAsBytes(),
        inputHash,
        reason: 'source must remain unchanged',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'coverless input and metadata-copy failure keep playable output',
    () async {
      if (ffmpegPath.isEmpty) return;
      final bareSource = File(p.join(tempDir!.path, 'bare.mp3'));
      final generated = await Process.run(ffmpegPath, [
        '-hide_banner',
        '-loglevel',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=330:sample_rate=44100',
        '-t',
        '0.5',
        '-c:a',
        'libmp3lame',
        bareSource.path,
      ]);
      expect(generated.exitCode, 0);
      final engine = DesktopFfmpegEngine();
      expect(
        (await engine.detect(customExecutablePath: ffmpegPath)).isReady,
        isTrue,
      );
      final noTagTask = ConversionTask(
        id: 'no-tags',
        source: MediaFile(path: bareSource.path),
        targetFormat: 'flac',
        options: ConversionOptions(
          audioEncoder: 'flac',
          threads: 1,
          outputDirectory: tempDir!.path,
          overwritePolicy: OverwritePolicy.overwrite,
        ),
      );
      final noTagCommand = const FfmpegCommandBuilder().build(noTagTask);
      expect((await engine.run(noTagCommand).result).isSuccess, isTrue);
      expect(
        await ConversionMetadataPreserver.preserve(
          sourcePath: bareSource.path,
          outputPath: noTagCommand.outputPath,
        ),
        ConversionMetadataResult.noTags,
      );
      await _expectPlayableAudio(
        ffmpegPath,
        ffprobePath,
        noTagCommand.outputPath,
      );

      final tagged = File('test/fixtures/audio_tags/sample.flac');
      final failureTask = ConversionTask(
        id: 'copy-failure',
        source: MediaFile(path: tagged.path),
        targetFormat: 'mp3',
        options: ConversionOptions(
          audioEncoder: 'libmp3lame',
          threads: 1,
          outputDirectory: tempDir!.path,
          fileNameTemplate: 'copy-failure.{ext}',
          overwritePolicy: OverwritePolicy.overwrite,
        ),
      );
      final failureCommand = const FfmpegCommandBuilder().build(failureTask);
      expect((await engine.run(failureCommand).result).isSuccess, isTrue);
      expect(
        await ConversionMetadataPreserver.preserve(
          sourcePath: tagged.path,
          outputPath: failureCommand.outputPath,
          writer: ({required filePath, required edit}) async =>
              throw StateError('injected metadata write failure'),
        ),
        ConversionMetadataResult.failed,
      );
      await _expectPlayableAudio(
        ffmpegPath,
        ffprobePath,
        failureCommand.outputPath,
      );

      final oversizedSource = File(
        p.join(tempDir!.path, 'oversized-cover.flac'),
      );
      await File(
        'test/fixtures/audio_tags/sample.flac',
      ).copy(oversizedSource.path);
      await AudioMetadataWriter.writeTags(
        filePath: oversizedSource.path,
        edit: AudioTagEdit(
          coverBytes: Uint8List(ConversionMetadataPreserver.maxCoverBytes + 1),
          coverMime: 'image/png',
        ),
      );
      AudioTagEdit? boundedEdit;
      await ConversionMetadataPreserver.preserve(
        sourcePath: oversizedSource.path,
        outputPath: p.join(tempDir!.path, 'bounded.mp3'),
        writer: ({required filePath, required edit}) async {
          boundedEdit = edit;
          throw StateError('stop after inspecting bounded edit');
        },
      );
      expect(boundedEdit?.clearCover, isTrue);
      expect(boundedEdit?.coverBytes, isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'ConversionEngine copies metadata after success and stop wins during copy',
    () async {
      if (ffmpegPath.isEmpty) return;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final source = File(p.join(tempDir!.path, 'routed-source.flac'));
      await File('test/fixtures/audio_tags/sample.flac').copy(source.path);
      await AudioMetadataWriter.writeTags(
        filePath: source.path,
        edit: const AudioTagEdit(
          title: 'Routed title',
          artist: 'Routed artist',
          album: 'Routed album',
          albumArtist: 'Routed album artist',
          trackNumber: '9/11',
          year: '2025',
          lyrics: '[00:00.00]Routed lyrics',
        ),
      );
      final engine = DesktopFfmpegEngine();
      expect(
        (await engine.detect(customExecutablePath: ffmpegPath)).isReady,
        isTrue,
      );
      final enteredCopy = Completer<void>();
      final releaseCopy = Completer<void>();
      var copyCount = 0;
      late ConversionEngine conversion;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(
              AppSettings(outputDirectory: tempDir!.path, concurrency: 1),
              prefs,
            ),
          ),
          ffmpegEngineProvider.overrideWithValue(engine),
          ffmpegStatusProvider.overrideWith(() => _ReadyFfmpegNotifier()),
          conversionEngineProvider.overrideWith((ref) {
            conversion = ConversionEngine(
              ref: ref,
              metadataCopier:
                  ({required sourcePath, required outputPath}) async {
                    copyCount++;
                    if (copyCount > 1) {
                      return ConversionMetadataResult.failed;
                    }
                    final result = await ConversionMetadataPreserver.preserve(
                      sourcePath: sourcePath,
                      outputPath: outputPath,
                    );
                    if (!enteredCopy.isCompleted) enteredCopy.complete();
                    await releaseCopy.future;
                    return result;
                  },
            );
            ref.onDispose(conversion.dispose);
            conversion.init();
            return conversion;
          }),
        ],
      );
      addTearDown(container.dispose);
      await container.read(ffmpegStatusProvider.future);
      container
          .read(queueProvider.notifier)
          .addFiles(
            [MediaFile(path: source.path)],
            targetFormat: 'mp3',
            options: ConversionOptions(
              audioEncoder: 'libmp3lame',
              threads: 1,
              outputDirectory: tempDir!.path,
              fileNameTemplate: 'routed.{ext}',
              overwritePolicy: OverwritePolicy.overwrite,
            ),
          );
      final taskId = container.read(queueProvider).single.id;
      container.read(conversionEngineProvider).start();

      await enteredCopy.future.timeout(const Duration(seconds: 30));
      final outputPath = container.read(queueProvider).single.outputPath!;
      final copied = await AudioMetadataReader.readFromFile(outputPath);
      expect(copied.title, 'Routed title');
      expect(copied.artist, 'Routed artist');
      expect(copied.lyrics, '[00:00.00]Routed lyrics');
      conversion.stop();
      releaseCopy.complete();
      for (var i = 0; i < 100; i++) {
        if (container.read(queueProvider).single.status ==
            TaskStatus.canceled) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final finalTask = container.read(queueProvider).single;
      expect(finalTask.id, taskId);
      expect(finalTask.status, TaskStatus.canceled);
      await _expectPlayableAudio(ffmpegPath, ffprobePath, outputPath);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      container
          .read(queueProvider.notifier)
          .addFiles(
            [MediaFile(path: source.path)],
            targetFormat: 'mp3',
            options: ConversionOptions(
              audioEncoder: 'libmp3lame',
              threads: 1,
              outputDirectory: tempDir!.path,
              fileNameTemplate: 'routed-failure.{ext}',
              overwritePolicy: OverwritePolicy.overwrite,
            ),
          );
      final failedCopyTaskId = container.read(queueProvider).last.id;
      conversion.start();
      ConversionTask? failedCopyTask;
      for (var i = 0; i < 150; i++) {
        failedCopyTask = container
            .read(queueProvider)
            .firstWhere((task) => task.id == failedCopyTaskId);
        if (failedCopyTask.isFinished) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(failedCopyTask!.status, TaskStatus.completed);
      await _expectPlayableAudio(
        ffmpegPath,
        ffprobePath,
        failedCopyTask.outputPath!,
      );
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

class _ReadyFfmpegNotifier extends FfmpegStatusNotifier {
  @override
  Future<FfmpegEngineStatus> build() async => const FfmpegEngineStatus(
    isReady: true,
    version: 'test',
    resolvedExecutablePath: 'ffmpeg',
  );
}

Future<void> _expectPlayableAudio(
  String ffmpegPath,
  String ffprobePath,
  String path,
) async {
  final decode = await Process.run(ffmpegPath, [
    '-hide_banner',
    '-loglevel',
    'error',
    '-i',
    path,
    '-f',
    'null',
    '-',
  ]);
  expect(decode.exitCode, 0, reason: 'audio decode failed: ${decode.stderr}');
  final probe = await _probeJson(ffprobePath, path);
  final streams = probe['streams'] as List<dynamic>;
  expect(
    streams.any(
      (raw) => (raw as Map<String, dynamic>)['codec_type'] == 'audio',
    ),
    isTrue,
  );
  expect(
    streams.where((raw) {
      final stream = raw as Map<String, dynamic>;
      return stream['codec_type'] == 'video' &&
          ((stream['disposition'] as Map<String, dynamic>?)?['attached_pic'] !=
              1);
    }),
    isEmpty,
    reason: 'audio output must not contain a video stream',
  );
}

Future<Map<String, dynamic>> _probeJson(String ffprobePath, String path) async {
  final result = await Process.run(ffprobePath, [
    '-v',
    'error',
    '-print_format',
    'json',
    '-show_format',
    '-show_streams',
    path,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

Future<void> _runVideoAndAudio({
  required Directory tempDir,
  required String ffprobePath,
  required File videoSource,
  required File audioSource,
  required String label,
  required FfmpegEngineSource expectedSource,
  required FfmpegDetector detector,
  String? customExecutablePath,
}) async {
  final engine = DesktopFfmpegEngine(detector: detector);
  final status = await engine.detect(
    customExecutablePath: customExecutablePath,
  );
  expect(status.isReady, isTrue, reason: '$label should detect ffmpeg');
  expect(status.source, expectedSource);

  await _convert(
    tempDir: tempDir,
    ffprobePath: ffprobePath,
    engine: engine,
    label: '$label-video',
    input: videoSource,
    targetExtension: 'mkv',
    options: const ConversionOptions(
      videoEncoder: 'mpeg4',
      audioEncoder: 'aac',
      threads: 1,
    ),
    expectedType: MediaType.video,
  );
  await _convert(
    tempDir: tempDir,
    ffprobePath: ffprobePath,
    engine: engine,
    label: '$label-audio',
    input: audioSource,
    targetExtension: 'm4a',
    options: const ConversionOptions(audioEncoder: 'aac', threads: 1),
    expectedType: MediaType.audio,
  );
}

Future<void> _convert({
  required Directory tempDir,
  required String ffprobePath,
  required DesktopFfmpegEngine engine,
  required String label,
  required File input,
  required String targetExtension,
  required ConversionOptions options,
  required MediaType expectedType,
}) async {
  final task = ConversionTask(
    id: 'accept_$label',
    source: MediaFile(path: input.path),
    targetFormat: targetExtension,
    options: options.copyWith(
      outputDirectory: tempDir.path,
      overwritePolicy: OverwritePolicy.overwrite,
    ),
  );
  final command = const FfmpegCommandBuilder().build(task);
  final progress = <ProgressUpdate>[];
  final handle = engine.run(command);
  final progressSubscription = handle.progress.listen(progress.add);

  final result = await handle.result;
  await progressSubscription.cancel();

  expect(result.isSuccess, isTrue, reason: '$label: ${result.error}');
  final output = File(command.outputPath);
  expect(output.existsSync(), isTrue, reason: '$label should create output');
  expect(output.lengthSync(), greaterThan(0));

  final info = await Ffprobe(ffprobePath: ffprobePath).probe(output.path);
  expect(
    info.type,
    expectedType,
    reason: '$label should produce $expectedType',
  );
}

Future<String> _findExecutable(String name) async {
  final pathVar = Platform.environment['PATH'];
  if (pathVar == null || pathVar.isEmpty) return '';

  final separator = Platform.isWindows ? ';' : ':';
  final extensions = Platform.isWindows
      ? const ['.exe', '.cmd', '.bat', '.com']
      : const [''];

  for (final dir in pathVar.split(separator)) {
    final directory = dir.trim();
    if (directory.isEmpty) continue;
    for (final ext in extensions) {
      final candidate = p.join(directory, '$name$ext');
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return '';
}
