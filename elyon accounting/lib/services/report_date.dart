/// Calendar dates in the desktop's local timezone. Date-only values retain
/// their calendar day; timestamps with offsets are converted to local time.
class ReportDate {
  static String cleanNoteTimestamps(Object? value) {
    final text = '${value ?? ''}';
    return text.replaceAllMapped(
      RegExp(
        r'\b(\d{4}-\d{2}-\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?\b',
      ),
      (match) {
        final date = match.group(1)!;
        final hour = match.group(2)!;
        final minute = match.group(3)!;
        final second = match.group(4) ?? '00';
        return hour == '00' && minute == '00' && second == '00'
            ? date
            : '$date $hour:$minute';
      },
    );
  }

  static String key(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static DateTime? parse(Object? value, {bool sqliteUtc = false}) {
    final text = '${value ?? ''}'.trim();
    if (text.isEmpty) return null;
    final dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text);
    var input = text;
    // SQLite CURRENT_TIMESTAMP produces UTC without an offset.
    if (sqliteUtc &&
        !dateOnly &&
        RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(\.\d+)?$')
            .hasMatch(text)) {
      input = '${text.replaceFirst(' ', 'T')}Z';
    }
    return DateTime.tryParse(input)?.toLocal();
  }

  static String? effective(Map<String, dynamic> row) {
    for (final field in [
      'approved_at',
      'posted_at',
      'effective_date',
      'invoice_date',
      'voucher_date',
      'occurred_at',
      'created_at'
    ]) {
      final date = parse(row[field]);
      if (date != null) return date.toIso8601String();
    }
    return null;
  }
}
