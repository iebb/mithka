//
//  video_gallery_routing.dart
//
//  Where a tapped video plays.
//

import '../../tdlib/td_models.dart';

/// Whether tapping a video opens the media gallery on that video's page.
///
/// A plain video message is one page of the chat's photo/video stream, so the
/// reader keeps swiping through the neighbouring pictures instead of landing in
/// a video-only queue. Everything else keeps the full-screen player: GIFs and
/// video notes are not gallery pages, a rich-message block's synthetic message
/// borrows the host's id but carries its own media ([gallery] is matched on the
/// picture, not only the id), and a desktop window or an open split pane is
/// already a player of its own.
bool videoOpensInGallery({
  required ChatMessage message,
  required List<ChatMessage> gallery,
  required bool desktopWindow,
  required bool splitOpen,
}) {
  if (desktopWindow || splitOpen) return false;
  if (message.contentType != 'messageVideo' || message.image == null) {
    return false;
  }
  return gallery.any(
    (candidate) =>
        candidate.id == message.id && candidate.image?.id == message.image?.id,
  );
}
