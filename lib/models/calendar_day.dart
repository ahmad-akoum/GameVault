/// A civil date. UTC is used only for date arithmetic, never to reinterpret
/// the zone in which a saved calendar day was recorded.
DateTime calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

String calendarKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DateTime parseCalendarDay(String key) {
  final date = DateTime.tryParse('${key}T00:00:00Z');
  if (date == null || calendarKey(date) != key) {
    throw const FormatException('Invalid calendar date');
  }
  return date;
}
