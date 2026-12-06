int consolidatedReportCoveredTaskCount({
  required String description,
  required int linkedTaskCount,
}) {
  final marker = 'المهام المشمولة في التقرير:';
  final markerIndex = description.indexOf(marker);
  if (markerIndex < 0) return linkedTaskCount;

  final listSection = description.substring(markerIndex + marker.length);
  final blankLineIndex = listSection.indexOf('\n\n');
  final taskList = blankLineIndex < 0
      ? listSection
      : listSection.substring(0, blankLineIndex);
  final listedTaskCount = RegExp(r'(?m)^[ \t]*\d+\.[ \t]+\S')
      .allMatches(taskList)
      .length;

  return listedTaskCount > linkedTaskCount ? listedTaskCount : linkedTaskCount;
}
