import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_document_bridge.dart';
import 'package:mithka/settings/downloads_storage/desktop_document_download.dart';

void main() {
  test('child pins its slot and separates start from completion', () async {
    addTearDown(() => DesktopDocumentDownload.childRequest = null);
    var started = false;
    var sent = 0;
    bindDocumentChild(
      {'accountSlot': 2, 'chatId': 8},
      send: (payload) async {
        sent++;
        expect(payload['chatId'], 8);
        final doc = payload['document'] as List;
        expect(doc.skip(1), [-9, 20, 31, '_report.pdf', false]);
        final id = doc.first;
        expect(receiveDocumentUpdate({'id': id, 'started': true}), isTrue);
        expect(started, isTrue);
        return receiveDocumentUpdate({'id': id, 'path': 'D:/report.pdf'});
      },
    );
    Future<DesktopDocumentResult> request(int slot) =>
        DesktopDocumentDownload.childRequest!(
          accountSlot: slot,
          chatId: -9,
          messageId: 20,
          fileId: 31,
          name: '../report.pdf',
          choose: false,
          onStarted: () => started = true,
        );
    expect((await request(3)).error, isNotNull);
    expect(sent, 0);
    expect((await request(2)).path, 'D:/report.pdf');
    expect(sent, 1);
  });
}
