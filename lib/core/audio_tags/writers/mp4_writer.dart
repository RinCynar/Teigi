import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/audio_tag_writer_exception.dart';
import 'package:teigi/core/audio_tags/parsers/mp4_parser.dart';

/// Pure Dart writer for M4A (MP4 container with iTunes metadata atoms).
///
/// Modifies or appends iTunes metadata atoms inside `moov/udta/meta/ilst` while preserving
/// the underlying audio frames inside `mdat` byte-for-byte without re-encoding, and adjusts
/// chunk offsets (`stco`/`co64`) to prevent audio corruption when metadata size changes.
class Mp4Writer {
  static const Set<String> _handledItemTypes = {
    '©nam', 'titl',
    '©ART', 'art ',
    '©alb', 'albm',
    'aART',
    '©day', 'year',
    'trkn',
    '©lyr',
    'covr',
  };

  static Uint8List write(Uint8List originalBytes, AudioTagEdit edit) {
    if (originalBytes.length < 8) {
      throw const AudioTagWriterException('Cannot write tags: M4A file too small');
    }

    // 1. Locate top-level atoms
    final moovAtom = findMp4ChildAtom(originalBytes, 0, originalBytes.length, 'moov');
    if (moovAtom == null) {
      throw const AudioTagWriterException('Not a valid M4A container: missing moov atom');
    }
    final mdatAtom = findMp4ChildAtom(originalBytes, 0, originalBytes.length, 'mdat');
    if (mdatAtom == null) {
      throw const AudioTagWriterException('Not a valid M4A container: missing mdat atom');
    }

    final moovStart = moovAtom.atomStart;
    final moovEnd = moovAtom.dataEnd;
    final oldMoovLen = moovEnd - moovStart;
    final moovBytes = originalBytes.sublist(moovStart, moovEnd);

    // 2. Parse atoms inside moov
    final udtaAtom = findMp4ChildAtom(moovBytes, 8, moovBytes.length, 'udta');
    Uint8List? udtaBytes;
    int udtaStartInMoov = -1;
    int udtaEndInMoov = -1;

    if (udtaAtom != null) {
      udtaStartInMoov = udtaAtom.atomStart;
      udtaEndInMoov = udtaAtom.dataEnd;
      udtaBytes = moovBytes.sublist(udtaStartInMoov, udtaEndInMoov);
    }

    // 3. Extract existing ilst items and meta child atoms
    final preservedItems = <String, Uint8List>{};
    Uint8List? existingHdlr;
    if (udtaBytes != null) {
      final metaAtom = findMp4ChildAtom(udtaBytes, 8, udtaBytes.length, 'meta');
      if (metaAtom != null) {
        final metaContentStart = metaAtom.dataStart + 4;
        final hdlrAtom = findMp4ChildAtom(udtaBytes, metaContentStart, metaAtom.dataEnd, 'hdlr') ??
            findMp4ChildAtom(udtaBytes, metaAtom.dataStart, metaAtom.dataEnd, 'hdlr');
        if (hdlrAtom != null) {
          existingHdlr = udtaBytes.sublist(hdlrAtom.atomStart, hdlrAtom.dataEnd);
        }
        var ilstAtom = findMp4ChildAtom(udtaBytes, metaContentStart, metaAtom.dataEnd, 'ilst');
        ilstAtom ??= findMp4ChildAtom(udtaBytes, metaAtom.dataStart, metaAtom.dataEnd, 'ilst');
        if (ilstAtom != null) {
          int offset = ilstAtom.dataStart;
          while (offset + 8 <= ilstAtom.dataEnd) {
            final itemSize = (udtaBytes[offset] << 24) |
                (udtaBytes[offset + 1] << 16) |
                (udtaBytes[offset + 2] << 8) |
                udtaBytes[offset + 3];
            if (itemSize < 8 || offset + itemSize > ilstAtom.dataEnd) break;

            final itemType = latin1.decode(
              udtaBytes.sublist(offset + 4, offset + 8),
              allowInvalid: true,
            );
            final itemData = udtaBytes.sublist(offset, offset + itemSize);
            preservedItems[itemType] = itemData;
            offset += itemSize;
          }
        }
      }
    }

    // 4. Update items
    final newItems = <Uint8List>[];

    // Keep unrelated atoms (e.g. ©gen, ©cmt, disk, etc.)
    for (final entry in preservedItems.entries) {
      if (!_handledItemTypes.contains(entry.key)) {
        newItems.add(entry.value);
      }
    }

    // Title (©nam)
    if (edit.title != null) {
      if (edit.title!.isNotEmpty) {
        newItems.add(_createUtf8TextAtom('©nam', edit.title!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['©nam', '\xa9nam', 'titl']);
      if (existing != null) newItems.add(existing);
    }

    // Artist (©ART)
    if (edit.artist != null) {
      if (edit.artist!.isNotEmpty) {
        newItems.add(_createUtf8TextAtom('©ART', edit.artist!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['©ART', '\xa9ART', 'art ']);
      if (existing != null) newItems.add(existing);
    }

    // Album (©alb)
    if (edit.album != null) {
      if (edit.album!.isNotEmpty) {
        newItems.add(_createUtf8TextAtom('©alb', edit.album!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['©alb', '\xa9alb', 'albm']);
      if (existing != null) newItems.add(existing);
    }

    // Album Artist (aART)
    if (edit.albumArtist != null) {
      if (edit.albumArtist!.isNotEmpty) {
        newItems.add(_createUtf8TextAtom('aART', edit.albumArtist!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['aART']);
      if (existing != null) newItems.add(existing);
    }

    // Year (©day)
    if (edit.year != null) {
      if (edit.year!.isNotEmpty) {
        newItems.add(_createUtf8TextAtom('©day', edit.year!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['©day', '\xa9day', 'year']);
      if (existing != null) newItems.add(existing);
    }

    // Track Number (trkn)
    if (edit.trackNumber != null) {
      if (edit.trackNumber!.isNotEmpty) {
        newItems.add(_createTrackAtom(edit.trackNumber!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['trkn']);
      if (existing != null) newItems.add(existing);
    }

    // Lyrics (©lyr)
    if (edit.clearLyrics) {
      // Explicit removal: do not add ©lyr
    } else if (edit.lyrics != null) {
      if (edit.lyrics!.isNotEmpty) {
        newItems.add(_createUtf8TextAtom('©lyr', edit.lyrics!));
      }
    } else {
      final existing = _findExistingItem(preservedItems, ['©lyr', '\xa9lyr']);
      if (existing != null) newItems.add(existing);
    }

    // Cover art (covr)
    if (edit.clearCover) {
      // Explicit removal: do not add covr
    } else if (edit.coverBytes != null && edit.coverBytes!.isNotEmpty) {
      newItems.add(_createCoverAtom(
        edit.coverBytes!,
        mime: edit.coverMime ?? 'image/jpeg',
      ));
    } else {
      final existing = _findExistingItem(preservedItems, ['covr']);
      if (existing != null) newItems.add(existing);
    }

    // 5. Rebuild ilst, meta, and udta atoms
    final ilstPayloadBuilder = BytesBuilder(copy: false);
    for (final item in newItems) {
      ilstPayloadBuilder.add(item);
    }
    final ilstPayload = ilstPayloadBuilder.toBytes();
    final ilstAtom = _wrapAtom('ilst', ilstPayload);

    // meta atom: FullBox (4 bytes 0x00000000 version & flags) + hdlr + ilst
    final defaultHdlr = Uint8List.fromList([
      0, 0, 0, 33, // size 33
      0x68, 0x64, 0x6C, 0x72, // 'hdlr'
      0, 0, 0, 0, // version/flags
      0, 0, 0, 0, // predefined
      0x6D, 0x64, 0x69, 0x72, // 'mdir'
      0x61, 0x70, 0x70, 0x6C, // 'appl'
      0, 0, 0, 0, 0, 0, 0, 0, 0, // reserved
    ]);

    final metaPayloadBuilder = BytesBuilder(copy: false);
    metaPayloadBuilder.add([0, 0, 0, 0]); // FullBox flags
    metaPayloadBuilder.add(existingHdlr ?? defaultHdlr);
    metaPayloadBuilder.add(ilstAtom);
    final metaAtom = _wrapAtom('meta', metaPayloadBuilder.toBytes());

    // udta atom
    final udtaAtomNew = _wrapAtom('udta', metaAtom);

    // 6. Rebuild moov atom
    Uint8List newMoovBytes;
    if (udtaStartInMoov >= 0 && udtaEndInMoov >= udtaStartInMoov) {
      final moovBuilder = BytesBuilder(copy: false);
      moovBuilder.add(moovBytes.sublist(0, udtaStartInMoov));
      moovBuilder.add(udtaAtomNew);
      moovBuilder.add(moovBytes.sublist(udtaEndInMoov));
      final moovWithOldHeader = moovBuilder.toBytes();
      // Update moov size header
      final totalMoovLen = moovWithOldHeader.length;
      moovWithOldHeader[0] = (totalMoovLen >> 24) & 0xFF;
      moovWithOldHeader[1] = (totalMoovLen >> 16) & 0xFF;
      moovWithOldHeader[2] = (totalMoovLen >> 8) & 0xFF;
      moovWithOldHeader[3] = totalMoovLen & 0xFF;
      newMoovBytes = moovWithOldHeader;
    } else {
      // udta did not exist in moov, append it
      final moovBuilder = BytesBuilder(copy: false);
      moovBuilder.add(moovBytes);
      moovBuilder.add(udtaAtomNew);
      final moovWithOldHeader = moovBuilder.toBytes();
      final totalMoovLen = moovWithOldHeader.length;
      moovWithOldHeader[0] = (totalMoovLen >> 24) & 0xFF;
      moovWithOldHeader[1] = (totalMoovLen >> 16) & 0xFF;
      moovWithOldHeader[2] = (totalMoovLen >> 8) & 0xFF;
      moovWithOldHeader[3] = totalMoovLen & 0xFF;
      newMoovBytes = moovWithOldHeader;
    }

    final newMoovLen = newMoovBytes.length;
    final delta = newMoovLen - oldMoovLen;

    // 7. Adjust chunk offsets in stco / co64 if moov is before mdat and size changed
    if (delta != 0 && moovStart < mdatAtom.atomStart) {
      _adjustChunkOffsets(newMoovBytes, threshold: moovEnd, delta: delta);
    }

    // 8. Assemble final file: replace moov atom, preserving mdat audio data byte-for-byte!
    final out = BytesBuilder(copy: false);
    out.add(originalBytes.sublist(0, moovStart));
    out.add(newMoovBytes);
    out.add(originalBytes.sublist(moovEnd));

    return out.toBytes();
  }

  static Uint8List? _findExistingItem(Map<String, Uint8List> map, List<String> candidates) {
    for (final c in candidates) {
      if (map.containsKey(c)) return map[c];
    }
    return null;
  }

  static Uint8List _wrapAtom(String type, Uint8List payload) {
    final size = 8 + payload.length;
    final typeBytes = latin1.encode(type);
    final out = Uint8List(size);
    final bd = out.buffer.asByteData();
    bd.setUint32(0, size, Endian.big);
    out.setRange(4, 8, typeBytes);
    out.setRange(8, size, payload);
    return out;
  }

  static Uint8List _createUtf8TextAtom(String atomType, String text) {
    final textBytes = utf8.encode(text);
    // data atom: size(4) + 'data' + typeIndicator(4: 1=UTF-8) + locale(4: 0) + text
    final dataSize = 16 + textBytes.length;
    final dataAtom = Uint8List(dataSize);
    final bd = dataAtom.buffer.asByteData();
    bd.setUint32(0, dataSize, Endian.big);
    dataAtom.setRange(4, 8, [0x64, 0x61, 0x74, 0x61]); // 'data'
    bd.setUint32(8, 1, Endian.big); // 1 = UTF-8 text
    bd.setUint32(12, 0, Endian.big); // 0 = locale
    dataAtom.setRange(16, dataSize, textBytes);

    return _wrapAtom(atomType, dataAtom);
  }

  static Uint8List _createTrackAtom(String trackText) {
    int track = 0;
    int total = 0;
    if (trackText.contains('/')) {
      final parts = trackText.split('/');
      track = int.tryParse(parts[0].trim()) ?? 0;
      total = int.tryParse(parts[1].trim()) ?? 0;
    } else {
      track = int.tryParse(trackText.trim()) ?? 0;
    }

    // 8-byte payload: 2 reserved, 2 track, 2 total, 2 reserved
    final payload = [
      0, 0,
      (track >> 8) & 0xFF, track & 0xFF,
      (total >> 8) & 0xFF, total & 0xFF,
      0, 0,
    ];

    final dataSize = 16 + payload.length;
    final dataAtom = Uint8List(dataSize);
    final bd = dataAtom.buffer.asByteData();
    bd.setUint32(0, dataSize, Endian.big);
    dataAtom.setRange(4, 8, [0x64, 0x61, 0x74, 0x61]); // 'data'
    bd.setUint32(8, 0, Endian.big); // 0 = implicit/reserved
    bd.setUint32(12, 0, Endian.big);
    dataAtom.setRange(16, dataSize, payload);

    return _wrapAtom('trkn', dataAtom);
  }

  static Uint8List _createCoverAtom(Uint8List imageBytes, {required String mime}) {
    final isPng = mime == 'image/png' ||
        (imageBytes.length >= 8 &&
            imageBytes[0] == 0x89 &&
            imageBytes[1] == 0x50 &&
            imageBytes[2] == 0x4E &&
            imageBytes[3] == 0x47);

    final typeIndicator = isPng ? 14 : 13; // 14 = PNG, 13 = JPEG
    final dataSize = 16 + imageBytes.length;
    final dataAtom = Uint8List(dataSize);
    final bd = dataAtom.buffer.asByteData();
    bd.setUint32(0, dataSize, Endian.big);
    dataAtom.setRange(4, 8, [0x64, 0x61, 0x74, 0x61]); // 'data'
    bd.setUint32(8, typeIndicator, Endian.big);
    bd.setUint32(12, 0, Endian.big);
    dataAtom.setRange(16, dataSize, imageBytes);

    return _wrapAtom('covr', dataAtom);
  }

  /// Recursively traverses atoms inside [moovBytes] and updates all chunk offsets
  /// in `stco` (32-bit) and `co64` (64-bit) boxes where offset >= [threshold].
  static void _adjustChunkOffsets(
    Uint8List moovBytes, {
    required int threshold,
    required int delta,
  }) {
    _traverseAndAdjust(moovBytes, 8, moovBytes.length, threshold, delta);
  }

  static void _traverseAndAdjust(
    Uint8List bytes,
    int start,
    int end,
    int threshold,
    int delta,
  ) {
    int offset = start;
    while (offset + 8 <= end) {
      final size = (bytes[offset] << 24) |
          (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          bytes[offset + 3];
      if (size < 8) break;
      final type = latin1.decode(
        bytes.sublist(offset + 4, offset + 8),
        allowInvalid: true,
      );
      final atomEnd = math.min(offset + size, end);

      if (type == 'stco') {
        // stco: 4 size, 4 'stco', 4 ver/flags, 4 entryCount, N * 4 offsets
        if (offset + 16 <= atomEnd) {
          final bd = bytes.buffer.asByteData(bytes.offsetInBytes, bytes.lengthInBytes);
          final entryCount = bd.getUint32(offset + 12, Endian.big);
          int entryOffset = offset + 16;
          for (int i = 0; i < entryCount && entryOffset + 4 <= atomEnd; i++) {
            final currentVal = bd.getUint32(entryOffset, Endian.big);
            if (currentVal >= threshold) {
              bd.setUint32(entryOffset, currentVal + delta, Endian.big);
            }
            entryOffset += 4;
          }
        }
      } else if (type == 'co64') {
        // co64: 4 size, 4 'co64', 4 ver/flags, 4 entryCount, N * 8 offsets
        if (offset + 16 <= atomEnd) {
          final bd = bytes.buffer.asByteData(bytes.offsetInBytes, bytes.lengthInBytes);
          final entryCount = bd.getUint32(offset + 12, Endian.big);
          int entryOffset = offset + 16;
          for (int i = 0; i < entryCount && entryOffset + 8 <= atomEnd; i++) {
            final currentVal = bd.getUint64(entryOffset, Endian.big);
            if (currentVal >= threshold) {
              bd.setUint64(entryOffset, currentVal + delta, Endian.big);
            }
            entryOffset += 8;
          }
        }
      } else if (type == 'trak' || type == 'mdia' || type == 'minf' || type == 'stbl') {
        // Container box: recurse into children
        _traverseAndAdjust(bytes, offset + 8, atomEnd, threshold, delta);
      }

      offset = atomEnd;
    }
  }
}
