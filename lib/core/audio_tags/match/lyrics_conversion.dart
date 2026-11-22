import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';

enum ChineseScript { original, simplified, traditional }

enum BilingualLayout { interleaved, merged }

enum LyricsFormat { line, word, ttml }

class LyricsConversion {
  static const _assetRoot = 'assets/opencc-1.1.9/';
  static const maxLyricsLength = 1024 * 1024;

  static Future<String> convert(String input, ChineseScript script) async {
    if (script == ChineseScript.original || input.isEmpty) return input;
    final toTraditional = script == ChineseScript.traditional;
    final phraseAsset = toTraditional ? 'STPhrases.txt' : 'TSPhrases.txt';
    final characterAsset = toTraditional
        ? 'STCharacters.txt'
        : 'TSCharacters.txt';
    final phraseData = await rootBundle.load('$_assetRoot$phraseAsset');
    final characterData = await rootBundle.load('$_assetRoot$characterAsset');
    return Isolate.run(() => _convertBytesInWorker(
          input,
          phraseData.buffer.asUint8List(
            phraseData.offsetInBytes,
            phraseData.lengthInBytes,
          ),
          characterData.buffer.asUint8List(
            characterData.offsetInBytes,
            characterData.lengthInBytes,
          ),
        ));
  }

  static Future<String> formatAndConvert({
    required String? lineLyrics,
    String? wordLyrics,
    String? ttmlLyrics,
    String? translation,
    String? romanization,
    required LyricsFormat format,
    required bool includeBilingual,
    required BilingualLayout layout,
    required ChineseScript script,
  }) async {
    Uint8List? phraseBytes;
    Uint8List? characterBytes;
    if (script != ChineseScript.original) {
      final toTraditional = script == ChineseScript.traditional;
      final phraseData = await rootBundle.load(
        '$_assetRoot${toTraditional ? 'STPhrases.txt' : 'TSPhrases.txt'}',
      );
      final characterData = await rootBundle.load(
        '$_assetRoot${toTraditional ? 'STCharacters.txt' : 'TSCharacters.txt'}',
      );
      phraseBytes = phraseData.buffer.asUint8List(
        phraseData.offsetInBytes,
        phraseData.lengthInBytes,
      );
      characterBytes = characterData.buffer.asUint8List(
        characterData.offsetInBytes,
        characterData.lengthInBytes,
      );
    }
    return Isolate.run(
      () => _formatAndConvertInWorker(
        lineLyrics: lineLyrics,
        wordLyrics: wordLyrics,
        ttmlLyrics: ttmlLyrics,
        translation: translation,
        romanization: romanization,
        format: format,
        includeBilingual: includeBilingual,
        layout: layout,
        script: script,
        phraseBytes: phraseBytes,
        characterBytes: characterBytes,
      ),
    );
  }

  static String _convertBytesInWorker(
    String input,
    Uint8List phraseBytes,
    Uint8List characterBytes,
  ) => _convertInWorker(
    input,
    utf8.decode(phraseBytes),
    utf8.decode(characterBytes),
  );

  static String _convertInWorker(
    String input,
    String phraseData,
    String characterData,
  ) {
    final phrases = _readTable(phraseData);
    final characters = _readTable(characterData);
    final trie = _buildTrie(phrases);
    final source = input.runes.toList(growable: false);
    final output = StringBuffer();
    for (var i = 0; i < source.length;) {
      var node = trie;
      String? replacement;
      var consumed = 0;
      for (var j = i; j < source.length; j++) {
        final next = node[source[j]];
        if (next is! Map<int, Object?>) break;
        node = next;
        final value = node[-1];
        if (value is String) {
          replacement = value;
          consumed = j - i + 1;
        }
      }
      if (replacement != null) {
        output.write(replacement);
        i += consumed;
      } else {
        output.write(
          characters[String.fromCharCode(source[i])] ??
              String.fromCharCode(source[i]),
        );
        i++;
      }
    }
    return output.toString();
  }

  static Map<int, Object?> _buildTrie(Map<String, String> phrases) {
    final root = <int, Object?>{};
    for (final entry in phrases.entries) {
      var node = root;
      for (final rune in entry.key.runes) {
        node =
            node.putIfAbsent(rune, () => <int, Object?>{}) as Map<int, Object?>;
      }
      node[-1] = entry.value;
    }
    return root;
  }

  static Map<String, String> _readTable(String data) {
    final table = <String, String>{};
    for (final line in data.split('\n')) {
      final separator = line.indexOf('\t');
      if (separator <= 0) continue;
      final key = line.substring(0, separator).trim();
      final value = line.substring(separator + 1).trim().split(' ').first;
      if (key.isNotEmpty && value.isNotEmpty) table[key] = value;
    }
    return table;
  }
}

String _formatAndConvertInWorker({
  required String? lineLyrics,
  String? wordLyrics,
  String? ttmlLyrics,
  String? translation,
  String? romanization,
  required LyricsFormat format,
  required bool includeBilingual,
  required BilingualLayout layout,
  required ChineseScript script,
  Uint8List? phraseBytes,
  Uint8List? characterBytes,
}) {
  final formatted = LyricsFormatter.format(
    lineLyrics: lineLyrics,
    wordLyrics: wordLyrics,
    ttmlLyrics: ttmlLyrics,
    translation: translation,
    romanization: romanization,
    format: format,
    includeBilingual: includeBilingual,
    layout: layout,
    script: script,
  );
  if (script == ChineseScript.original ||
      phraseBytes == null ||
      characterBytes == null) {
    return formatted;
  }
  return _convertTextNodes(
    formatted,
    utf8.decode(phraseBytes),
    utf8.decode(characterBytes),
  );
}

String _convertTextNodes(
  String input,
  String phraseData,
  String characterData,
) {
  final protected = RegExp(
    r'(<!--.*?-->|<!\[CDATA\[.*?\]\]>|<\?.*?\?>|<[^>]*>|&(?:#\d+|#x[0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]+);|\[\d{1,3}:\d{2}(?:\.\d{1,3})?\])',
    dotAll: true,
  );
  final output = StringBuffer();
  var offset = 0;
  for (final match in protected.allMatches(input)) {
    if (match.start > offset) {
      output.write(LyricsConversion._convertInWorker(
        input.substring(offset, match.start), phraseData, characterData,
      ));
    }
    output.write(match.group(0));
    offset = match.end;
  }
  if (offset < input.length) {
    output.write(LyricsConversion._convertInWorker(
      input.substring(offset), phraseData, characterData,
    ));
  }
  return output.toString();
}

class LyricsFormatter {
  static String format({
    required String? lineLyrics,
    required LyricsFormat format,
    String? wordLyrics,
    String? ttmlLyrics,
    String? translation,
    String? romanization,
    required bool includeBilingual,
    required BilingualLayout layout,
    required ChineseScript script,
  }) {
    if ((lineLyrics?.length ?? 0) > LyricsConversion.maxLyricsLength ||
        (wordLyrics?.length ?? 0) > LyricsConversion.maxLyricsLength ||
        (ttmlLyrics?.length ?? 0) > LyricsConversion.maxLyricsLength ||
        (translation?.length ?? 0) > LyricsConversion.maxLyricsLength ||
        (romanization?.length ?? 0) > LyricsConversion.maxLyricsLength) {
      return (lineLyrics?.length ?? 0) <= LyricsConversion.maxLyricsLength
          ? lineLyrics ?? ''
          : '';
    }
    final hasTtml = ttmlLyrics != null && _isTtml(ttmlLyrics);
    final source =
        format == LyricsFormat.word && (wordLyrics?.trim().isNotEmpty ?? false)
        ? wordLyrics!
        : format == LyricsFormat.ttml && hasTtml
        ? ttmlLyrics
        : lineLyrics ?? '';
    if (!includeBilingual) return source;
    final secondaryTracks = [translation, romanization]
        .where((value) => value?.trim().isNotEmpty == true)
        .cast<String>()
        .toList(growable: false);
    if (secondaryTracks.isEmpty) return source;
    if (format == LyricsFormat.ttml && hasTtml) {
      return _mergeTtmlTracks(source, secondaryTracks, layout);
    }
    return _mergeTimedTracks(source, secondaryTracks, layout);
  }

  static bool _isTtml(String? value) {
    if (value == null || value.trim().isEmpty) return false;
    final text = value.trim();
    return _hasBalancedTtmlTags(text) &&
        RegExp(r'<tt(?:\s|>)', caseSensitive: false).hasMatch(text) &&
        RegExp(r'<p\b[^>]*>', caseSensitive: false).hasMatch(text) &&
        RegExp(r'</p\s*>', caseSensitive: false).hasMatch(text);
  }

  static bool _hasBalancedTtmlTags(String input) {
    final xml = input
        .replaceAll(RegExp(r'<\?xml\b.*?\?>', dotAll: true), '')
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
        .replaceAll(RegExp(r'<!\[CDATA\[.*?\]\]>', dotAll: true), '');
    if (RegExp(r'&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)').hasMatch(xml)) {
      return false;
    }
    if (RegExp(r'<!DOCTYPE', caseSensitive: false).hasMatch(xml)) return false;
    final document = xml.trim();
    if (!RegExp(r'^<tt(?:\s|>)', caseSensitive: false).hasMatch(document) ||
        !RegExp(r'</tt\s*>$', caseSensitive: false).hasMatch(document) ||
        RegExp(r'<tt(?:\s|>)', caseSensitive: false)
                .allMatches(document)
                .length !=
            1) {
      return false;
    }
    final stack = <String>[];
    final tags = RegExp(r'<(/?)([A-Za-z][\w:.-]*)(?:\s[^<>]*?)?(/?)>');
    var offset = 0;
    for (final match in tags.allMatches(xml)) {
      final gap = xml.substring(offset, match.start);
      if (gap.contains('<') || gap.contains('>')) {
        return false;
      }
      offset = match.end;
      final tag = match.group(0)!;
      if (tag.split('"').length.isEven || tag.split("'").length.isEven) {
        return false;
      }
      final name = match.group(2)!.toLowerCase();
      if (match.group(1) == '/') {
        if (stack.isEmpty || stack.removeLast() != name) {
          return false;
        }
      } else if (match.group(3) != '/') {
        stack.add(name);
      }
    }
    if (xml.substring(offset).contains('<') ||
        xml.substring(offset).contains('>')) {
      return false;
    }
    return stack.isEmpty;
  }

  static String _mergeTimedTracks(
    String primary,
    List<String> secondaryTracks,
    BilingualLayout layout,
  ) {
    final secondaryByTime = <int, List<String>>{};
    for (final track in secondaryTracks) {
      for (final entry in _timedLines(track)) {
        final millis = _lrcTimeMillis(entry.time);
        if (millis != null) (secondaryByTime[millis] ??= <String>[]).add(entry.text);
      }
    }
    if (secondaryByTime.isEmpty) return primary;
    final output = <String>[];
    for (final line in primary.split('\n')) {
      final match = RegExp(
        r'^(\[\d{1,3}:\d{2}(?:\.\d{1,3})?\])',
      ).firstMatch(line);
      if (match == null) {
        output.add(line);
        continue;
      }
      final time = match.group(1)!;
      final primaryTime = _lrcTimeMillis(time);
      final others = primaryTime == null
          ? const <String>[]
          : secondaryByTime[primaryTime] ?? const <String>[];
      if (others.isEmpty) {
        output.add(line);
      } else if (layout == BilingualLayout.merged) {
        output.add('$line / ${others.join(' / ')}');
      } else {
        output.add(line);
        output.add(others.map((text) => '$time$text').join('\n'));
      }
    }
    return output.join('\n');
  }

  static String _mergeTtmlTracks(
    String source,
    List<String> secondaryTracks,
    BilingualLayout layout,
  ) {
    final secondaryByTime = <int, List<String>>{};
    for (final track in secondaryTracks) {
      for (final entry in _timedLines(track)) {
        final millis = _lrcTimeMillis(entry.time);
        if (millis != null) (secondaryByTime[millis] ??= []).add(entry.text);
      }
    }
    if (secondaryByTime.isEmpty) return source;
    return source.replaceAllMapped(
      RegExp(r'<p\b([^>]*)>(.*?)</p\s*>', caseSensitive: false, dotAll: true),
      (match) {
        final attrs = match.group(1) ?? '';
        final begin = RegExp(
          r'''\bbegin\s*=\s*["']([^"']+)["']''',
          caseSensitive: false,
        ).firstMatch(attrs)?.group(1);
        final millis = begin == null ? null : _ttmlTimeMillis(begin);
        final others = millis == null ? null : secondaryByTime[millis];
        if (others == null || others.isEmpty) return match.group(0)!;
        final escaped = others.map(_escapeXml).join(' ');
        final separator = layout == BilingualLayout.interleaved ? '<br/>' : ' ';
        return '<p$attrs>${match.group(2)}$separator<span data-teigi-bilingual="true">$escaped</span></p>';
      },
    );
  }

  static String _escapeXml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static int? _lrcTimeMillis(String value) {
    final match = RegExp(
      r'^\[(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?\]$',
    ).firstMatch(value);
    if (match == null) return null;
    final fraction = (match.group(3) ?? '').padRight(3, '0');
    return ((int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!)) *
            1000) +
        (fraction.isEmpty ? 0 : int.parse(fraction));
  }

  static int? _ttmlTimeMillis(String value) {
    final parts = value.split(':');
    if (parts.length == 2 || parts.length == 3) {
      final seconds = double.tryParse(parts.last);
      final minutes = int.tryParse(parts[parts.length - 2]);
      final hours = parts.length == 3 ? int.tryParse(parts.first) : 0;
      if (seconds != null && minutes != null && hours != null) {
        return (((hours * 60) + minutes) * 60 * 1000 + seconds * 1000).round();
      }
    }
    final seconds = RegExp(r'^(\d+(?:\.\d+)?)s$').firstMatch(value);
    return seconds == null
        ? null
        : ((double.tryParse(seconds[1]!) ?? 0) * 1000).round();
  }

  static Iterable<({String time, String text})> _timedLines(
    String value,
  ) sync* {
    for (final line in value.split('\n')) {
      final match = RegExp(
        r'^(\[\d{1,3}:\d{2}(?:\.\d{1,3})?\])(.*)$',
      ).firstMatch(line.trim());
      if (match != null && match.group(2)!.trim().isNotEmpty) {
        yield (time: match.group(1)!, text: match.group(2)!.trim());
      }
    }
  }
}
