/// Exception thrown when audio tag writing, validation, or file replacement fails.
class AudioTagWriterException implements Exception {
  final String message;
  final String? filePath;
  final String? format;
  final Object? cause;

  const AudioTagWriterException(
    this.message, {
    this.filePath,
    this.format,
    this.cause,
  });

  @override
  String toString() {
    final buffer = StringBuffer('AudioTagWriterException: $message');
    if (filePath != null) buffer.write(' (file: $filePath)');
    if (format != null) buffer.write(' (format: $format)');
    if (cause != null) buffer.write(' caused by: $cause');
    return buffer.toString();
  }
}
