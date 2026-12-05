/// Builds a private Storage object key compatible with the task attachment
/// policies, which require the task UUID as the first path segment.
String buildTaskAttachmentStoragePath({
  required String taskId,
  required String userId,
  required String uniqueId,
  required String fileName,
}) {
  final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  return '${taskId.trim()}/${userId.trim()}/${uniqueId.trim()}-$safeName';
}
