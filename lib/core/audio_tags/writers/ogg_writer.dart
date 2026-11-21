import 'dart:convert';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/audio_tag_writer_exception.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';
import 'package:teigi/core/audio_tags/parsers/ogg_parser.dart';

/// Pure Dart writer for OGG (Vorbis & Opus) audio containers.
///
/// Modifies or adds Vorbis Comments and embedded pictures while preserving the underlying
/// audio packets byte-for-byte without re-encoding. Supports packet spanning across multiple
/// Ogg pages when metadata grows, recalculates page sequence numbers and CRC32 checksums.
class OggWriter {
  static Uint8List write(Uint8List originalBytes, AudioTagEdit edit) {
    if (originalBytes.length < 28 ||
        originalBytes[0] != 0x4F || // 'O'
        originalBytes[1] != 0x67 || // 'g'
        originalBytes[2] != 0x67 || // 'g'
        originalBytes[3] != 0x53) { // 'S'
      throw const AudioTagWriterException('Not a valid Ogg stream (missing OggS magic)');
    }

    // 1. Parse all pages in the original stream
    final pages = _parseAllOggPages(originalBytes);
    if (pages.isEmpty) {
      throw const AudioTagWriterException('Empty Ogg stream');
    }

    final page0 = pages[0];
    if ((page0.flags & 0x02) == 0) {
      throw const AudioTagWriterException('First Ogg page must be BOS (Beginning of Stream)');
    }

    final serialNumber = page0.serialNumber;

    // 2. Extract packets from initial header pages
    final extractedPackets = <Uint8List>[];
    List<int> currentPkt = [];
    int headerPagesCount = 0;
    bool isVorbis = false;
    bool isOpus = false;

    for (int i = 0; i < pages.length; i++) {
      final p = pages[i];
      headerPagesCount++;

      int payloadOffset = 0;
      for (int s = 0; s < p.segTable.length; s++) {
        final segLen = p.segTable[s];
        currentPkt.addAll(p.payload.sublist(payloadOffset, payloadOffset + segLen));
        payloadOffset += segLen;
        if (segLen < 255) {
          extractedPackets.add(Uint8List.fromList(currentPkt));
          currentPkt = [];

          if (extractedPackets.length == 1) {
            final p1 = extractedPackets[0];
            if (p1.length > 7 &&
                p1[0] == 1 &&
                ascii.decode(p1.sublist(1, 7), allowInvalid: true) == 'vorbis') {
              isVorbis = true;
            } else if (p1.length >= 8 &&
                ascii.decode(p1.sublist(0, 8), allowInvalid: true) == 'OpusHead') {
              isOpus = true;
            } else {
              throw const AudioTagWriterException('Unsupported Ogg codec (only Vorbis and Opus supported)');
            }
          }

          if (isVorbis && extractedPackets.length == 3) {
            break;
          }
          if (isOpus && extractedPackets.length == 2) {
            break;
          }
        }
      }

      if ((isVorbis && extractedPackets.length >= 3) ||
          (isOpus && extractedPackets.length >= 2)) {
        break;
      }
    }

    if (extractedPackets.length < 2) {
      throw const AudioTagWriterException('Ogg stream missing comment packet');
    }

    final commentPacket = extractedPackets[1];
    Uint8List? setupPacket;
    if (isVorbis && extractedPackets.length >= 3) {
      setupPacket = extractedPackets[2];
    }

    // 3. Parse existing comments and vendor
    String vendor = 'Teigi';
    final comments = <String, String>{};

    if (isVorbis) {
      if (commentPacket.length > 7 && commentPacket[0] == 3) {
        final parsed = _parseVorbisCommentsWithVendor(commentPacket.sublist(7));
        vendor = parsed.vendor;
        comments.addAll(parsed.comments);
      }
    } else if (isOpus) {
      if (commentPacket.length > 8) {
        final parsed = _parseVorbisCommentsWithVendor(commentPacket.sublist(8));
        vendor = parsed.vendor;
        comments.addAll(parsed.comments);
      }
    }

    // 4. Update comments based on edit
    if (edit.title != null) {
      if (edit.title!.isNotEmpty) {
        comments['TITLE'] = edit.title!;
      } else {
        comments.remove('TITLE');
      }
    }

    if (edit.artist != null) {
      if (edit.artist!.isNotEmpty) {
        comments['ARTIST'] = edit.artist!;
      } else {
        comments.remove('ARTIST');
      }
    }

    if (edit.album != null) {
      if (edit.album!.isNotEmpty) {
        comments['ALBUM'] = edit.album!;
      } else {
        comments.remove('ALBUM');
      }
    }

    if (edit.albumArtist != null) {
      comments.remove('ALBUM ARTIST');
      if (edit.albumArtist!.isNotEmpty) {
        comments['ALBUMARTIST'] = edit.albumArtist!;
      } else {
        comments.remove('ALBUMARTIST');
      }
    }

    if (edit.year != null) {
      comments.remove('YEAR');
      if (edit.year!.isNotEmpty) {
        comments['DATE'] = edit.year!;
      } else {
        comments.remove('DATE');
      }
    }

    if (edit.trackNumber != null) {
      comments.remove('TRACK');
      if (edit.trackNumber!.isNotEmpty) {
        comments['TRACKNUMBER'] = edit.trackNumber!;
      } else {
        comments.remove('TRACKNUMBER');
      }
    }

    // Lyrics
    if (edit.clearLyrics) {
      comments.remove('LYRICS');
      comments.remove('UNSYNCEDLYRICS');
    } else if (edit.lyrics != null) {
      comments.remove('UNSYNCEDLYRICS');
      if (edit.lyrics!.isNotEmpty) {
        comments['LYRICS'] = edit.lyrics!;
      } else {
        comments.remove('LYRICS');
      }
    }

    // Cover art: base64-encoded METADATA_BLOCK_PICTURE
    if (edit.clearCover) {
      comments.remove('METADATA_BLOCK_PICTURE');
    } else if (edit.coverBytes != null && edit.coverBytes!.isNotEmpty) {
      final picBlock = buildFlacPictureBlockPayload(
        coverBytes: edit.coverBytes!,
        mime: edit.coverMime ?? 'image/jpeg',
      );
      comments['METADATA_BLOCK_PICTURE'] = base64.encode(picBlock);
    }

    // 5. Serialize new comment packet
    final newCommentPayload = serializeVorbisCommentPayload(vendor, comments);
    final commentPktBuilder = BytesBuilder(copy: false);
    if (isVorbis) {
      commentPktBuilder.add([3, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]); // \x03vorbis
      commentPktBuilder.add(newCommentPayload);
      commentPktBuilder.addByte(1); // Vorbis framing bit
    } else {
      commentPktBuilder.add(ascii.encode('OpusTags'));
      commentPktBuilder.add(newCommentPayload);
    }
    final newCommentPacketBytes = commentPktBuilder.toBytes();

    // 6. Generate Ogg pages for the new comment packet (and setup packet if Vorbis)
    final packetsToPack = <Uint8List>[newCommentPacketBytes];
    if (setupPacket != null) {
      packetsToPack.add(setupPacket);
    }

    final newHeaderPages = _packPacketsIntoOggPages(
      packetsToPack,
      serialNumber: serialNumber,
      startSeq: 1,
    );

    // 7. Extract remaining audio stream pages from original
    if (headerPagesCount >= pages.length) {
      throw const AudioTagWriterException('No audio pages found in Ogg stream');
    }
    final audioPages = pages.sublist(headerPagesCount);

    // Sequence delta: how many pages we inserted or removed compared to original header pages
    final oldMetadataPagesCount = headerPagesCount - 1; // Excluding Page 0 (BOS)
    final newMetadataPagesCount = newHeaderPages.length;
    final seqDelta = newMetadataPagesCount - oldMetadataPagesCount;

    // 8. Re-sequence audio pages if seqDelta != 0
    final adjustedAudioPageBytes = <Uint8List>[];
    for (final ap in audioPages) {
      if (seqDelta != 0) {
        final newSeq = ap.seqNum + seqDelta;
        final raw = Uint8List.fromList(ap.rawPageBytes);
        final bd = raw.buffer.asByteData();
        bd.setUint32(18, newSeq, Endian.little);
        // Zero out checksum before recomputing
        bd.setUint32(22, 0, Endian.little);
        final newCrc = computeOggCrc(raw);
        bd.setUint32(22, newCrc, Endian.little);
        adjustedAudioPageBytes.add(raw);
      } else {
        adjustedAudioPageBytes.add(ap.rawPageBytes);
      }
    }

    // 9. Assemble output: Page 0 + newHeaderPages + adjustedAudioPages
    final out = BytesBuilder(copy: false);
    out.add(page0.rawPageBytes);
    for (final nhp in newHeaderPages) {
      out.add(nhp);
    }
    for (final aap in adjustedAudioPageBytes) {
      out.add(aap);
    }

    return out.toBytes();
  }

  static List<_OggRawPage> _parseAllOggPages(Uint8List bytes) {
    final list = <_OggRawPage>[];
    int offset = 0;

    while (offset + 27 <= bytes.length) {
      if (bytes[offset] != 0x4F ||
          bytes[offset + 1] != 0x67 ||
          bytes[offset + 2] != 0x67 ||
          bytes[offset + 3] != 0x53) {
        break;
      }

      final flags = bytes[offset + 5];
      final granule = bytes.buffer.asByteData().getInt64(offset + 6, Endian.little);
      final serial = bytes.buffer.asByteData().getUint32(offset + 14, Endian.little);
      final seq = bytes.buffer.asByteData().getUint32(offset + 18, Endian.little);
      final numSegs = bytes[offset + 26];

      if (offset + 27 + numSegs > bytes.length) break;
      final segTable = bytes.sublist(offset + 27, offset + 27 + numSegs);
      final payloadLen = segTable.fold<int>(0, (a, b) => a + b);
      final totalPageLen = 27 + numSegs + payloadLen;

      if (offset + totalPageLen > bytes.length) break;

      final payload = bytes.sublist(offset + 27 + numSegs, offset + totalPageLen);
      final raw = bytes.sublist(offset, offset + totalPageLen);

      list.add(_OggRawPage(
        flags: flags,
        granulePos: granule,
        serialNumber: serial,
        seqNum: seq,
        segTable: segTable,
        payload: payload,
        rawPageBytes: raw,
      ));

      offset += totalPageLen;
    }

    return list;
  }

  static ({String vendor, Map<String, String> comments}) _parseVorbisCommentsWithVendor(
    Uint8List data,
  ) {
    if (data.length < 8) return (vendor: 'Teigi', comments: <String, String>{});

    int offset = 0;
    final vendorLen = data[offset] |
        (data[offset + 1] << 8) |
        (data[offset + 2] << 16) |
        (data[offset + 3] << 24);
    offset += 4;
    String vendor = 'Teigi';
    if (offset + vendorLen <= data.length) {
      vendor = utf8.decode(data.sublist(offset, offset + vendorLen), allowMalformed: true);
      offset += vendorLen;
    }

    final comments = <String, String>{};
    if (offset + 4 <= data.length) {
      final commentCount = data[offset] |
          (data[offset + 1] << 8) |
          (data[offset + 2] << 16) |
          (data[offset + 3] << 24);
      offset += 4;

      for (int i = 0; i < commentCount && offset + 4 <= data.length; i++) {
        final commentLen = data[offset] |
            (data[offset + 1] << 8) |
            (data[offset + 2] << 16) |
            (data[offset + 3] << 24);
        offset += 4;
        if (offset + commentLen > data.length) break;

        final commentStr = utf8.decode(
          data.sublist(offset, offset + commentLen),
          allowMalformed: true,
        );
        offset += commentLen;

        final eqIdx = commentStr.indexOf('=');
        if (eqIdx > 0) {
          final key = commentStr.substring(0, eqIdx).toUpperCase().trim();
          final value = commentStr.substring(eqIdx + 1).trim();
          comments[key] = value;
        }
      }
    }

    return (vendor: vendor, comments: comments);
  }

  /// Packs a list of logical packets into Ogg pages, properly splitting segments
  /// across pages when a packet exceeds the single-page 255 segment limit.
  static List<Uint8List> _packPacketsIntoOggPages(
    List<Uint8List> packets, {
    required int serialNumber,
    required int startSeq,
  }) {
    final resultPages = <Uint8List>[];
    int currentSeq = startSeq;

    // Convert each packet into lacing segments
    final packetSegments = <List<int>>[];
    for (final pkt in packets) {
      final segs = <int>[];
      int remaining = pkt.length;
      while (remaining >= 255) {
        segs.add(255);
        remaining -= 255;
      }
      segs.add(remaining); // < 255 (or 0 if multiple of 255)
      packetSegments.add(segs);
    }

    int pktIdx = 0;
    int segIdxInPkt = 0;
    int pktByteOffset = 0;
    bool isPacketContinued = false;

    while (pktIdx < packets.length) {
      final pageSegs = <int>[];
      final pagePayloadBuilder = BytesBuilder(copy: false);
      final pageFlags = isPacketContinued ? 0x01 : 0x00;

      while (pktIdx < packets.length && pageSegs.length < 255) {
        final segs = packetSegments[pktIdx];
        final pktBytes = packets[pktIdx];

        while (segIdxInPkt < segs.length && pageSegs.length < 255) {
          final segLen = segs[segIdxInPkt];
          pageSegs.add(segLen);
          if (segLen > 0) {
            pagePayloadBuilder.add(
              pktBytes.sublist(pktByteOffset, pktByteOffset + segLen),
            );
            pktByteOffset += segLen;
          }
          segIdxInPkt++;
        }

        if (segIdxInPkt >= segs.length) {
          // Packet finished!
          pktIdx++;
          segIdxInPkt = 0;
          pktByteOffset = 0;
          isPacketContinued = false;
        } else {
          // Packet didn't finish, page reached capacity
          isPacketContinued = true;
          break;
        }
      }

      final pagePayload = pagePayloadBuilder.toBytes();
      final page = _buildOggPage(
        flags: pageFlags,
        granulePos: 0,
        serialNumber: serialNumber,
        seqNum: currentSeq++,
        segTable: pageSegs,
        payload: pagePayload,
      );
      resultPages.add(page);
    }

    return resultPages;
  }

  static Uint8List _buildOggPage({
    required int flags,
    required int granulePos,
    required int serialNumber,
    required int seqNum,
    required List<int> segTable,
    required Uint8List payload,
  }) {
    final numSegs = segTable.length;
    final totalLen = 27 + numSegs + payload.length;
    final out = Uint8List(totalLen);
    final bd = out.buffer.asByteData();

    // Magic: 'OggS'
    out[0] = 0x4F;
    out[1] = 0x67;
    out[2] = 0x67;
    out[3] = 0x53;
    out[4] = 0; // Version
    out[5] = flags;
    bd.setInt64(6, granulePos, Endian.little);
    bd.setUint32(14, serialNumber, Endian.little);
    bd.setUint32(18, seqNum, Endian.little);
    bd.setUint32(22, 0, Endian.little); // Checksum 0 during calc
    out[26] = numSegs;
    out.setRange(27, 27 + numSegs, segTable);
    out.setRange(27 + numSegs, totalLen, payload);

    final crc = computeOggCrc(out);
    bd.setUint32(22, crc, Endian.little);

    return out;
  }
}

class _OggRawPage {
  final int flags;
  final int granulePos;
  final int serialNumber;
  final int seqNum;
  final Uint8List segTable;
  final Uint8List payload;
  final Uint8List rawPageBytes;

  _OggRawPage({
    required this.flags,
    required this.granulePos,
    required this.serialNumber,
    required this.seqNum,
    required this.segTable,
    required this.payload,
    required this.rawPageBytes,
  });
}
