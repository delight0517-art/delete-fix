import 'package:app_delete_assistant/ai/drive_chat_intent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('routes explicit Drive file transfer requests only', () {
    expect(
      isDriveFileMoveRequest('Move one test file to Google Drive'),
      isTrue,
    );
    expect(isDriveFileMoveRequest('구글 드라이브에 파일 옮겨줘'), isTrue);
    expect(isDriveFileMoveRequest('Google Drive를 설명해 줘'), isFalse);
    expect(requestsExistingDriveFileMove('Google Drive에서 파일을 찾아 옮겨줘'), isTrue);
    expect(
      requestsExistingDriveFileMove('Move one local file to Google Drive'),
      isFalse,
    );
  });
}
