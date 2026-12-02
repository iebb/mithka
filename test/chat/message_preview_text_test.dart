//
//  message_preview_text_test.dart
//
//  Reply markers, the composer's reply banner and forward rows all read one
//  preview string now. A music file used to leave the marker empty (its title
//  lives in `message.music`, not `text`) and a contact/poll/video note said
//  nothing; this pins a preview for every kind, plus the fallback label.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_preview_text.dart';
import 'package:mithka/tdlib/td_models.dart';

import '../support/l10n_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixtures = L10nFixtures.load()..install();

  ChatMessage message(
    String type, {
    String text = '',
    MessageMusic? music,
    MessageVoice? voice,
    MessageDocument? document,
    MessageContactCard? contact,
    MessagePoll? poll,
    bool outgoing = false,
    int callDuration = 0,
    String? callDiscardReason,
    bool isCall = false,
  }) => ChatMessage(
    id: 1,
    isOutgoing: outgoing,
    text: text,
    date: 1,
    contentType: type,
    music: music,
    voice: voice,
    document: document,
    contact: contact,
    poll: poll,
    callDuration: callDuration,
    callDiscardReason: callDiscardReason,
    isCall: isCall,
  );

  test('a music message previews its title and performer', () {
    expect(
      messagePreviewText(
        message(
          'messageAudio',
          music: MessageMusic(title: 'Night Drive', performer: 'Ada'),
        ),
      ),
      'Ada – Night Drive',
    );
    expect(
      messagePreviewText(
        message('messageAudio', music: MessageMusic(title: 'Solo')),
      ),
      'Solo',
    );
  });

  test('a voice note previews its transcription, else the kind', () {
    expect(
      messagePreviewText(
        message(
          'messageVoiceNote',
          voice: MessageVoice(
            file: null,
            duration: 3,
            transcription: 'see you at nine',
          ),
        ),
      ),
      'see you at nine',
    );
    expect(
      messagePreviewText(
        message(
          'messageVoiceNote',
          voice: MessageVoice(file: null, duration: 3),
        ),
      ),
      fixtures.en.strings['composerVoicePreview'],
    );
  });

  test('documents, contacts and polls preview their content', () {
    expect(
      messagePreviewText(
        message(
          'messageDocument',
          document: MessageDocument(
            fileName: 'plan.pdf',
            size: 10,
            ext: 'pdf',
            file: null,
          ),
        ),
      ),
      contains('plan.pdf'),
    );
    expect(
      messagePreviewText(
        message(
          'messageContact',
          contact: const MessageContactCard(
            phoneNumber: '+1',
            firstName: 'Ada',
            lastName: 'Lovelace',
            vcard: '',
            userId: 0,
          ),
        ),
      ),
      'Ada Lovelace',
    );
    expect(
      messagePreviewText(
        message(
          'messagePoll',
          poll: const MessagePoll(
            id: 7,
            question: 'Lunch?',
            description: '',
            options: [],
            totalVoterCount: 0,
            canGetVoters: false,
            canSeeResults: true,
            isAnonymous: true,
            allowsMultipleAnswers: false,
            allowsRevoting: false,
            isQuiz: false,
            isClosed: false,
            canAddOption: false,
          ),
        ),
      ),
      'Lunch?',
    );
  });

  test('a media message with no text names its kind', () {
    expect(
      messagePreviewText(message('messageVideoNote')),
      fixtures.en.strings['tdMessageVideoMessage'],
    );
    expect(
      messagePreviewText(message('messageSticker')),
      fixtures.en.strings['tdMessageStickerPreview'],
    );
    expect(
      messagePreviewText(message('messagePhoto')),
      fixtures.en.strings['composerImagePreview'],
    );
  });

  test('a caption wins over the kind label', () {
    expect(
      messagePreviewText(message('messagePhoto', text: 'the sunset')),
      'the sunset',
    );
    expect(messagePreviewText(message('messageText', text: 'hello')), 'hello');
  });

  test('a call previews its outcome', () {
    expect(
      messagePreviewText(
        message('messageCall', callDuration: 65, outgoing: true, isCall: true),
      ),
      contains('01:05'),
    );
    expect(
      messagePreviewText(
        message(
          'messageCall',
          callDiscardReason: 'callDiscardReasonMissed',
          isCall: true,
        ),
      ),
      fixtures.en.strings['messageBubbleCallMissed'],
    );
  });
}
