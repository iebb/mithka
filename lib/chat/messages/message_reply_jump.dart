/// Opens the message a reply marker quotes.
///
/// [messageId] is the quoted message the reader asked for.
/// [sourceMessageId] is the message that CARRIES the marker — the row the
/// reader was looking at. The reference client hands that id to `scrollToMessageId` as
/// `fromMessageId`, which becomes `returnToMessageId`: the page-down arrow
/// returns the reader to it (and selects it) instead of to the newest message.
typedef MessageReplyJump = void Function(int messageId, int sourceMessageId);
