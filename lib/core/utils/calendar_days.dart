/// Whole days from today to [day], as a wall calendar counts them: tomorrow
/// is 1 however late it is tonight, and yesterday is -1.
///
/// Counted between dates rather than hours. Where the clocks change, the day
/// they do is twenty-three hours long, and dividing hours by twenty-four made
/// tomorrow's quiz "today".
int daysFromToday(DateTime day, {DateTime? now}) =>
    daysBetween(now ?? DateTime.now(), day);

/// Whole days from [from] to [to], as a wall calendar counts them.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
