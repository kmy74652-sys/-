import 'package:alshaeri_mobile/core/task_attachment_storage_path.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('task UUID is the first storage path segment for RLS', () {
    const taskId = 'bb8308d3-85bf-4ca1-9d06-dc64a54b0261';
    final path = buildTaskAttachmentStoragePath(
      taskId: taskId,
      userId: 'employee-42',
      uniqueId: '12345-67890',
      fileName: 'صورة التقرير 1.jpg',
    );

    expect(path.split('/').first, taskId);
    expect(path.split('/')[1], 'employee-42');
    expect(path.split('/').last, matches(RegExp(r'^12345-67890-[_]+1\.jpg$')));
  });
}
