bool isDriveFileMoveRequest(String text) {
  final lower = text.toLowerCase();
  return (lower.contains('drive') || lower.contains('드라이브')) &&
      (lower.contains('move') ||
          lower.contains('옮') ||
          lower.contains('upload') ||
          lower.contains('업로드') ||
          lower.contains('전송') ||
          lower.contains('올려'));
}

bool requestsExistingDriveFileMove(String text) {
  final lower = text.toLowerCase();
  return lower.contains('drive에서') ||
      lower.contains('드라이브에서') ||
      lower.contains('from google drive') ||
      lower.contains('from drive');
}
