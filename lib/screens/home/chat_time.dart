const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The time of a chat in the overview: the clock time today, "Yesterday", the
/// weekday within the last six days, else the day of the month, with the year
/// if that is another one.
String chatTimeLabel(
  DateTime time,
  DateTime now, {
  required String Function(DateTime) clock,
  required String Function(DateTime) monthDay,
  required String Function(DateTime) date,
}) {
  final days = _daysAgo(time, now);
  if (days == 0) return clock(time);
  if (days == 1) return 'Yesterday';
  if (days > 1 && days < 7) return _weekdays[time.weekday - 1];
  return time.year == now.year ? monthDay(time) : date(time);
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The line in the header of a chat about when the contact was last there.
String lastOnlineLabel(
  DateTime time,
  DateTime now, {
  required String Function(DateTime) clock,
}) {
  final days = _daysAgo(time, now);
  if (days <= 0) return 'Last online ${clock(time)}';
  if (days == 1) return 'Last online yesterday, ${clock(time)}';
  final year = time.year == now.year ? '' : ' ${time.year}';
  return 'Last online ${time.day} ${_months[time.month - 1]}$year';
}

int _daysAgo(DateTime time, DateTime now) =>
    // Counted between calendar days in UTC, which all have 24 hours.
    DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(time.year, time.month, time.day)).inDays;

const _fullWeekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// The label above the messages of one day in a chat.
String chatDayLabel(
  DateTime time,
  DateTime now, {
  required String Function(DateTime) monthDay,
  required String Function(DateTime) date,
}) {
  final days = _daysAgo(time, now);
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days > 1 && days < 7) return _fullWeekdays[time.weekday - 1];
  return time.year == now.year ? monthDay(time) : date(time);
}
