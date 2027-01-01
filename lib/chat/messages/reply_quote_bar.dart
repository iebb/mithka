import 'package:flutter/material.dart';

import '../../components/desktop_affordances.dart';
import '../../tdlib/td_models.dart';

/// A compact reply bar for surfaces that do not own a [MessageBubble] (an image
/// album card). It carries the same language as the bubble's quote — a 3dp
/// accent rule, the quoted author in that colour, and a one-line preview — but
/// deliberately no rich-text/emoji decoration: an album spans several photos
/// and the bar must stay quiet above the grid.
class ReplyQuoteBar extends StatelessWidget {
  const ReplyQuoteBar({
    super.key,
    required this.message,
    required this.line,
    required this.faded,
    this.width,
    this.onTap,
  });

  final ChatMessage message;
  final Color line;
  final Color faded;
  final double? width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final sender = message.replyToSender ?? '';
    final preview = (message.replyPreviewText ?? '').trim();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: TapCursor(
        enabled: onTap != null,
        child: Container(
          width: width,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: line.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(4),
            border: Border(left: BorderSide(color: line, width: 3)),
          ),
          padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (sender.isNotEmpty)
                      Text(
                        sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.2,
                          fontWeight: FontWeight.w500,
                          color: line,
                        ),
                      ),
                    if (preview.isNotEmpty)
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.25,
                          color: faded,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
