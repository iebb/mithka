import '../l10n/app_localizations.dart';

/// The translated name of a message's kind; empty for plain text, which needs
/// none.
String messageKindLabel(String type) => switch (type) {
  '' || 'messageText' => '',
  'messagePhoto' => AppStrings.t(AppStringKeys.historyKindPhoto),
  'messageVideo' => AppStrings.t(AppStringKeys.historyKindVideo),
  'messageAnimation' => AppStrings.t(AppStringKeys.historyKindAnimation),
  'messageAudio' => AppStrings.t(AppStringKeys.historyKindAudio),
  'messageDocument' => AppStrings.t(AppStringKeys.historyKindDocument),
  'messageSticker' => AppStrings.t(AppStringKeys.historyKindSticker),
  'messageVoiceNote' => AppStrings.t(AppStringKeys.historyKindVoice),
  'messageVideoNote' => AppStrings.t(AppStringKeys.historyKindVideoNote),
  'messageLocation' ||
  'messageLiveLocation' ||
  'messageVenue' => AppStrings.t(AppStringKeys.historyKindLocation),
  'messageContact' => AppStrings.t(AppStringKeys.historyKindContact),
  'messagePoll' => AppStrings.t(AppStringKeys.historyKindPoll),
  'messageDice' => AppStrings.t(AppStringKeys.historyKindDice),
  'messageChecklist' => AppStrings.t(AppStringKeys.composerChecklist),
  _ => AppStrings.t(AppStringKeys.historyKindUnknown),
};
