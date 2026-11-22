import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/lyrics_conversion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Simplified to Traditional keeps hair and development distinct', () async {
    expect(
      await LyricsConversion.convert(
        '\u7406\u53d1\u5e97\u5934\u53d1\u4e0e\u53d1\u5c55',
        ChineseScript.traditional,
      ),
      '\u7406\u9aee\u5e97\u982d\u9aee\u8207\u767c\u5c55',
    );
  });

  test('Traditional to Simplified uses the reverse tables', () async {
    expect(
      await LyricsConversion.convert(
        '\u7406\u767c\u5e97\u982d\u767c',
        ChineseScript.simplified,
      ),
      '\u7406\u53d1\u5e97\u5934\u53d1',
    );
  });

  test('script conversion preserves timing, markup and unknown text', () async {
    const source = '[00:01.20]<b>\u5934\u53d1!</b> XYZ';
    expect(
      await LyricsConversion.convert(source, ChineseScript.original),
      source,
    );
    expect(
      await LyricsConversion.convert(source, ChineseScript.traditional),
      '[00:01.20]<b>\u982d\u9aee!</b> XYZ',
    );
  });

  test('TTML selection preserves XML and nested word timing spans', () {
    const ttml =
        '<tt xmlns="urn:ttml"><body><p begin="00:05.000">A &amp; <span begin="00:05.500" end="00:06.000">Timed</span> line</p></body></tt>';
    expect(
      LyricsFormatter.format(
        lineLyrics: '[00:02.00]fallback',
        ttmlLyrics: ttml,
        format: LyricsFormat.ttml,
        includeBilingual: false,
        layout: BilingualLayout.interleaved,
        script: ChineseScript.original,
      ),
      ttml,
    );
  });

  test('TTML bilingual entries pair by normalized timestamp and remain XML', () {
    const ttml =
        '<tt><body><p begin="00:05.000">Primary</p><p begin="00:10.000">Later</p></body></tt>';
    final result = LyricsFormatter.format(
      lineLyrics: null,
      ttmlLyrics: ttml,
      translation: '[00:10.00]Translated later\n[00:05.00]Translated first',
      format: LyricsFormat.ttml,
      includeBilingual: true,
      layout: BilingualLayout.merged,
      script: ChineseScript.original,
    );
    expect(
      result,
      contains(
        'Primary <span data-teigi-bilingual="true">Translated first</span></p>',
      ),
    );
    expect(
      result,
      contains(
        'Later <span data-teigi-bilingual="true">Translated later</span>',
      ),
    );
  });

  test('TTML bilingual text is XML escaped without changing source markup', () {
    const ttml =
        '<?xml version="1.0"?><tt xmlns="urn:ttml"><body><p begin="00:00:01.000">A &amp; <span begin="00:00:01.500" end="00:00:02.000">word</span></p></body></tt>';
    final result = LyricsFormatter.format(
      lineLyrics: null,
      ttmlLyrics: ttml,
      translation: '[00:01.00]<unsafe & text>',
      format: LyricsFormat.ttml,
      includeBilingual: true,
      layout: BilingualLayout.merged,
      script: ChineseScript.original,
    );
    expect(result, startsWith('<?xml version="1.0"?>'));
    expect(result, contains('xmlns="urn:ttml"'));
    expect(result, contains('begin="00:00:01.500" end="00:00:02.000"'));
    expect(
      result,
      contains('&lt;unsafe &amp; text&gt;</span>'),
    );
  });

  test('malformed TTML falls back to truthful line data', () {
    expect(
      LyricsFormatter.format(
        lineLyrics: '[00:02.00]fallback',
        ttmlLyrics: '<tt><p begin="00:05.000">broken',
        format: LyricsFormat.ttml,
        includeBilingual: false,
        layout: BilingualLayout.interleaved,
        script: ChineseScript.original,
      ),
      '[00:02.00]fallback',
    );
  });

  test(
    'bilingual timed tracks pair by timestamp with sparse shifted entries',
    () {
      final result = LyricsFormatter.format(
        lineLyrics: '[00:01.00]source one\n[00:02.00]source two',
        translation: '[00:02.00]translation two\n[00:01.00]translation one',
        romanization: '[00:01.00]romanized one\n[00:03.00]orphan',
        format: LyricsFormat.line,
        includeBilingual: true,
        layout: BilingualLayout.interleaved,
        script: ChineseScript.original,
      );
      expect(
        result,
        '[00:01.00]source one\n[00:01.00]translation one\n[00:01.00]romanized one\n[00:02.00]source two\n[00:02.00]translation two',
      );
      expect(result, isNot(contains('orphan')));
    },
  );

  test('merged layout keeps each timed lyric on one physical line', () {
    final result = LyricsFormatter.format(
      lineLyrics: '[00:01.0]Primary\n[00:02.00]Next',
      translation: '[00:01.00]Translated\n[00:03.00]Orphan',
      format: LyricsFormat.line,
      includeBilingual: true,
      layout: BilingualLayout.merged,
      script: ChineseScript.original,
    );
    expect(result, '[00:01.0]Primary / Translated\n[00:02.00]Next');
    expect(result, isNot(contains('Orphan')));
    expect(result.split('\n'), hasLength(2));
  });

  test('script conversion changes TTML text only', () async {
    const source =
        '<tt xmlns="urn:ttml"><body><p begin="00:01.000" data-note="\u5934\u53d1">\u5934\u53d1 &amp; <span end="00:02.000">\u53d1\u5c55</span></p></body></tt>';
    final result = await LyricsConversion.formatAndConvert(
      lineLyrics: null,
      ttmlLyrics: source,
      format: LyricsFormat.ttml,
      includeBilingual: false,
      layout: BilingualLayout.merged,
      script: ChineseScript.traditional,
    );
    expect(
      result,
      '<tt xmlns="urn:ttml"><body><p begin="00:01.000" data-note="\u5934\u53d1">\u982d\u9aee &amp; <span end="00:02.000">\u767c\u5c55</span></p></body></tt>',
    );
  });

  test('malformed and oversized TTML fall back to line lyrics', () {
    const line = '[00:01.00]fallback';
    expect(
      LyricsFormatter.format(
        lineLyrics: line,
        ttmlLyrics: '<tt><body><p>broken</body></tt>',
        format: LyricsFormat.ttml,
        includeBilingual: false,
        layout: BilingualLayout.interleaved,
        script: ChineseScript.original,
      ),
      line,
    );
    expect(
      LyricsFormatter.format(
        lineLyrics: line,
        ttmlLyrics:
            '<tt><body><p>${List.filled(LyricsConversion.maxLyricsLength + 1, 'x').join()}</p></body></tt>',
        format: LyricsFormat.ttml,
        includeBilingual: false,
        layout: BilingualLayout.interleaved,
        script: ChineseScript.original,
      ),
      line,
    );
  });
}
