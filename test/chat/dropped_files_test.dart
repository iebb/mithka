import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/composer/chat_media_drop_region.dart';
import 'package:mithka/chat/composer/outgoing_attachment.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../support/l10n_fixtures.dart';

void main() {
  test('a dropped file is sent as what it is', () {
    OutgoingAttachmentKind kind(String path) => droppedAttachment(path).kind;
    expect(kind('/a/photo.JPG'), OutgoingAttachmentKind.photo);
    expect(kind('/a/loop.gif'), OutgoingAttachmentKind.animation);
    expect(kind('/a/clip.mov'), OutgoingAttachmentKind.video);
    expect(kind('/a/song.mp3'), OutgoingAttachmentKind.audio);
    expect(kind('/a/report.pdf'), OutgoingAttachmentKind.document);
    expect(kind('/a/Makefile'), OutgoingAttachmentKind.document);
    expect(droppedAttachment('/a/b/report 1.pdf').fileName, 'report 1.pdf');
  });

  test('more than ten files go out in groups, none is left behind', () {
    final requests = buildAttachmentSendRequests(
      chatId: 5,
      attachments: [
        for (var i = 0; i < 23; i++) droppedAttachment('/a/report $i.pdf'),
      ],
    );
    final sent = [
      for (final request in requests)
        (request['input_message_contents'] as List?)?.length ?? 1,
    ];
    expect(sent, [10, 10, 3]);
  });

  test('the question names the number of files and the chat', () {
    L10nFixtures.load().install();
    String ask(int count) => AppStrings.plural(
      AppStringKeys.composerSendFilesQuestion,
      count,
      {'value1': count, 'value2': 'Alex'},
    );
    expect(ask(1), 'Send 1 file to Alex?');
    expect(ask(12), 'Send 12 files to Alex?');
  });
}
