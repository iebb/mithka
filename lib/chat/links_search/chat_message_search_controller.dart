//
//  chat_message_search_controller.dart
//
//  In-chat message search. The transcript never leaves the screen, so this
//  owns only the query, the paged `searchChatMessages` results, and the cursor
//  the search header, navigator, and results pane step through. Moving the
//  transcript to a hit stays the chat view's job; the controller announces it
//  through [ChatMessageSearchController.onActivateResult].
//

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import '../../app/adaptive_split_layout.dart';
import '../../chats/search_token_suggestions.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import 'chat_search_query.dart';

/// Width of the trailing results pane in a wide chat.
const double chatSearchResultsPaneWidth = 300;

/// A wide chat lists every hit beside the transcript and keeps the composer;
/// anything narrower steps through hits from a bottom navigator so the
/// transcript keeps the full width.
bool chatSearchUsesResultsPane({
  required Size windowSize,
  required double conversationWidth,
  TargetPlatform? platform,
  bool isWeb = kIsWeb,
}) =>
    usesSplitSelectionLayout(windowSize, platform: platform, isWeb: isWeb) &&
    conversationWidth >=
        chatSearchResultsPaneWidth + desktopConversationMinWidth;

/// Splits [text] around every occurrence of [query] so a result row can weight
/// the matched runs. Returns a single unstyled span when nothing matches.
List<InlineSpan> chatSearchHighlightSpans({
  required String text,
  required String query,
  required TextStyle matchStyle,
}) {
  final needle = query.trim();
  if (needle.isEmpty || text.isEmpty) return [TextSpan(text: text)];
  final haystack = text.toLowerCase();
  final lowerNeedle = needle.toLowerCase();
  final spans = <InlineSpan>[];
  var start = 0;
  while (start < text.length) {
    final index = haystack.indexOf(lowerNeedle, start);
    if (index < 0) break;
    if (index > start) spans.add(TextSpan(text: text.substring(start, index)));
    final end = index + needle.length;
    spans.add(TextSpan(text: text.substring(index, end), style: matchStyle));
    start = end;
  }
  if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
  return spans.isEmpty ? [TextSpan(text: text)] : spans;
}

/// The tri-state answer of a day probe: whether a local day holds any
/// message, as a single `getChatMessageByDate` anchor can prove it.
enum DateDayProbe {
  /// The anchor settled on a message inside the day: the day has messages.
  hasMessages,

  /// The anchor settled on a message from before the day: the day provably
  /// has no messages.
  empty,

  /// The anchor could not settle — an error (NOT_FOUND included, as TDLib
  /// answers for any date it cannot yet resolve), a non-message answer, or a
  /// closed session. Not proof of anything, never cached as final, and
  /// always re-probeable.
  unresolved,
}

/// What one `date:` lookup established, for the search header's calendar jump.
///
/// Four outcomes are deliberately distinct, because they mean different
/// things to the user:
/// - [current] is false when the lookup was superseded (search closed,
///   disposal, a newer pick, a results restart). The answer was abandoned, so
///   the caller must neither land nor toast.
/// - [emptyDay] is true only when the picked day provably has no messages:
///   its day-boundary anchor settled outside the day — the only empty-day
///   proof this lookup has. NOT_FOUND and any other error are not proof, so
///   they never set it. It is never used for a history walk that failed or
///   stopped early.
/// - [message], when non-null, is the first message of the picked day as
///   proven by a complete backward walk (see
///   [ChatMessageSearchController.messageAtDate]). When the walk exhausted
///   its stall budget for a day the predicate already proved has messages,
///   [message] is the day's ANCHOR — its latest message — so the jump still
///   lands inside the day instead of failing; [anchorFallback] reports that.
///
/// When [current] is true, [emptyDay] is false and [message] is null, the walk
/// could not prove which message began the day — a transport failure, a page
/// that stopped moving backwards, or a page that kept returning the boundary
/// message. That is "unresolved": the caller says so rather than claiming the
/// day is empty or presenting a mid-day message as its first.
typedef DateLookupResult = ({
  bool current,
  bool emptyDay,
  ChatMessage? message,
  bool anchorFallback,
});

/// One step of the backward history walk. Only
/// [ChatMessageSearchController.messageAtDate] constructs these.
enum _DateHistoryStep {
  /// The page lay entirely inside the picked day and moved the cursor to an
  /// older message: keep walking.
  advanced,

  /// The page proved what lies before it: it reached a message older than the
  /// picked day, came back empty, or reached the smallest possible server
  /// message id — the only signs that nothing older exists. The earliest
  /// in-day message seen is provably the day's first.
  proved,

  /// The page neither reached the day boundary nor produced a strictly older
  /// message: it returned only newer ids (ignoring the inclusive upper bound),
  /// nothing usable, or the cursor's own message alone. TDLib chooses its own
  /// page length, so a short page proves nothing about what lies before it:
  /// the cursor is retried a bounded number of times with a delay between
  /// retries, then the walk falls back to the anchor message instead of
  /// reading the short page as the beginning of the day.
  stalled,
}

/// The kinds of message an in-chat search can narrow to.
///
/// Labels and TDLib filter names are the ones global search already uses, so a
/// chat's filter strip reads the same as the search screen's category tabs.
enum ChatSearchFilter {
  all,
  media,
  photos,
  videos,
  links,
  files,
  music,
  voice;

  String get labelKey => switch (this) {
    ChatSearchFilter.all => AppStringKeys.sharedMediaFilterAll,
    ChatSearchFilter.photos => AppStringKeys.sharedMediaPhotos,
    ChatSearchFilter.videos => AppStringKeys.sharedMediaVideos,
    ChatSearchFilter.media => AppStringKeys.searchTabMedia,
    ChatSearchFilter.links => AppStringKeys.searchTabLinks,
    ChatSearchFilter.files => AppStringKeys.searchTabFiles,
    ChatSearchFilter.music => AppStringKeys.searchTabMusic,
    ChatSearchFilter.voice => AppStringKeys.searchTabVoiceMessages,
  };

  String get tdlibFilter => switch (this) {
    ChatSearchFilter.all => 'searchMessagesFilterEmpty',
    ChatSearchFilter.media => 'searchMessagesFilterPhotoAndVideo',
    ChatSearchFilter.photos => 'searchMessagesFilterPhoto',
    ChatSearchFilter.videos => 'searchMessagesFilterVideo',
    ChatSearchFilter.links => 'searchMessagesFilterUrl',
    ChatSearchFilter.files => 'searchMessagesFilterDocument',
    ChatSearchFilter.music => 'searchMessagesFilterAudio',
    ChatSearchFilter.voice => 'searchMessagesFilterVoiceNote',
  };

  /// Whether [message] belongs to this kind, mirroring TDLib's message index
  /// mask for the same filter. Used when the server rejects a combination the
  /// client has to narrow itself (a sender plus a kind).
  bool matches(ChatMessage message) => switch (this) {
    ChatSearchFilter.all => true,
    ChatSearchFilter.media =>
      message.contentType == 'messagePhoto' ||
          message.contentType == 'messageVideo',
    ChatSearchFilter.photos => message.contentType == 'messagePhoto',
    ChatSearchFilter.videos => message.contentType == 'messageVideo',
    ChatSearchFilter.links => message.textEntities.any(_isLinkEntity),
    ChatSearchFilter.files => message.contentType == 'messageDocument',
    ChatSearchFilter.music => message.contentType == 'messageAudio',
    ChatSearchFilter.voice => message.contentType == 'messageVoiceNote',
  };

  static bool _isLinkEntity(MessageTextEntity entity) =>
      entity.type == 'textEntityTypeUrl' ||
      entity.type == 'textEntityTypeEmailAddress' ||
      entity.type == 'textEntityTypeTextUrl';
}

/// Sender identity for a hit, resolved once per sender and shared by every
/// result row that quotes them.
class _SearchSender {
  const _SearchSender({required this.name, this.photo});

  final String name;
  final TdFileRef? photo;
}

/// Query, results, and cursor for search inside one open chat.
///
/// Results arrive newest-first, matching TDLib. "Older" therefore walks
/// forward through [results] and "newer" walks back, which is also the
/// direction the up/down controls point in the transcript.
class ChatMessageSearchController extends ChangeNotifier {
  ChatMessageSearchController({
    required this.chatId,
    TdClient? client,
    this.onActivateResult,
    this.autoActivateFirstResult = true,
  }) : _client = client ?? TdClient.shared;

  static const Duration _debounceDelay = Duration(milliseconds: 280);
  static const int _pageSize = 40;

  final int chatId;
  final TdClient _client;

  /// Called whenever the cursor lands on a hit.
  ///
  /// `automatic` marks the landing a fresh query performs on its own, which a
  /// caller must treat differently from a deliberate step: it happens on every
  /// keystroke's worth of results.
  final void Function(ChatMessage message, {required bool automatic})?
  onActivateResult;

  /// Whether a fresh query moves the cursor to its newest hit.
  ///
  /// A transcript wants that — the view follows what was typed. A surface that
  /// only lists hits does not: there is nothing to follow, and a marked first
  /// row would read as a choice the user did not make.
  final bool autoActivateFirstResult;

  final TextEditingController textController = TextEditingController();
  final FocusNode focusNode = FocusNode();

  final Map<int, _SearchSender> _senders = {};
  Timer? _debounce;
  int _runId = 0;

  /// Ownership token for calendar-jump lookups; a newer pick (or any run
  /// invalidation) abandons the older one so a stale response never lands.
  int _datePickId = 0;

  /// Per-day probe answers for the date-jump picker, keyed by the day's
  /// local-midnight epoch seconds. Only SETTLED answers are cached — a proven
  /// `hasMessages` or a proven `empty`. An unresolved answer (error, 404
  /// included, a non-message response, a closed session) is never cached, so
  /// a later probe can retry it after TDLib finishes loading that region.
  final Map<int, bool> _dateHasMessages = {};

  /// In-flight day probes, so the picker's probe round, its re-probe round and
  /// a concurrent confirm share one query per day instead of stacking them.
  final Map<int, Future<DateDayProbe>> _dateProbesInFlight = {};

  /// Monotonic session counter bumped by [open] and [close], so a picker sheet
  /// or lookup started in an older session is dropped after close/reopen.
  int _sessionId = 0;

  /// Current session token, or 0 when the search session is closed/disposed.
  int get sessionToken => _disposed || !_active ? 0 : _sessionId;

  /// Whether [token] still identifies the currently open search session.
  bool isCurrentSession(int token) =>
      !_disposed && _active && token != 0 && token == _sessionId;

  bool _disposed = false;
  bool _active = false;
  bool _loading = false;
  bool _loadingMore = false;
  String _query = '';
  int _totalCount = 0;
  int _nextFromMessageId = 0;
  int _activeIndex = -1;
  List<ChatMessage> _results = const [];
  ChatSearchFilter _filter = ChatSearchFilter.all;
  late final ChatSearchTokenSuggester _suggester = ChatSearchTokenSuggester(
    client: _client,
  );

  /// The sender narrowed to from the From picker; independent of the message
  /// kind filter and the typed text, so all three combine.
  _SearchSenderFilter? _committedSender;

  bool get isActive => _active;
  String get query => _query;
  List<ChatMessage> get results => _results;
  int get activeIndex => _activeIndex;
  ChatMessage? get activeResult =>
      _activeIndex >= 0 && _activeIndex < _results.length
      ? _results[_activeIndex]
      : null;
  int? get activeMessageId => activeResult?.id;

  /// The message-kind filter in force, independent of the sender filter and
  /// the typed text.
  ChatSearchFilter get filter => _filter;

  /// The sender picked from the From picker, if any.
  int? get senderUserId => _committedSender?.userId;
  String? get senderName => _committedSender?.name;

  /// A run is in flight, or one is queued behind the debounce.
  bool get isLoading => _loading || _debounce?.isActive == true;
  bool get hasQuery => _query.trim().isNotEmpty;

  /// Whether anything is being searched for. A narrowed filter, a typed
  /// `from:` token, or a sender committed from the suggestion list counts on
  /// its own — "every photo Bob sent" is a useful result set with no words
  /// typed.
  bool get hasSearch =>
      _query.trim().isNotEmpty ||
      filter != ChatSearchFilter.all ||
      _committedSender != null;
  bool get hasResults => _results.isNotEmpty;
  bool get hasMore => _nextFromMessageId != 0;

  /// TDLib reports the full match count even while only the first page is
  /// loaded; a short or exhausted response can still exceed it.
  int get matchCount => math.max(_totalCount, _results.length);

  /// The cursor's 1-based position, or 0 before anything is selected.
  int get matchPosition => _activeIndex < 0 ? 0 : _activeIndex + 1;

  bool get canStepOlder =>
      _activeIndex + 1 < _results.length || (hasMore && hasResults);
  bool get canStepNewer => _activeIndex > 0;

  void open({String? initialQuery}) {
    if (_disposed) return;
    final seed = initialQuery?.trim() ?? '';
    if (!_active) {
      _active = true;
      _sessionId++;
      notifyListeners();
    }
    if (seed.isNotEmpty && seed != _query) {
      textController.value = TextEditingValue(
        text: seed,
        selection: TextSelection.collapsed(offset: seed.length),
      );
      updateQuery(seed);
    }
    focusNode.requestFocus();
  }

  /// Opens the search with a sender filter already committed, without a
  /// query and without raising the keyboard: the hits are the sender's
  /// messages in this chat.
  void openFromSender({
    required int senderId,
    required String name,
    bool isChat = false,
  }) {
    if (_disposed) return;
    if (_active) close();
    if (_disposed) return;
    _active = true;
    _sessionId++;
    _query = '';
    _filter = ChatSearchFilter.all;
    _committedSender = _SearchSenderFilter(
      userId: senderId,
      name: name,
      isChat: isChat,
    );
    textController.clear();
    notifyListeners();
    _restart();
  }

  /// Sets the sender filter from the From picker, keeping the typed text and
  /// the message-kind filter so all three combine.
  void setSender({
    required int userId,
    required String name,
    bool isChat = false,
  }) {
    if (_disposed) return;
    _committedSender = _SearchSenderFilter(
      userId: userId,
      name: name,
      isChat: isChat,
    );
    _restart();
  }

  /// Sender candidates for the From picker; an empty query lists the chat's
  /// members, falling back to its recent authors when members cannot be read.
  Future<List<ChatSearchTokenSuggestion>> suggestSenders(String query) =>
      _suggester.suggest(
        ChatSearchActiveToken(
          kind: ChatSearchTokenKind.from,
          value: query.trim(),
          start: 0,
          end: 0,
        ),
        scopeChatId: chatId,
      );

  void close() {
    if (_disposed || !_active) return;
    _cancelRun();
    _sessionId++;
    _active = false;
    _query = '';
    _results = const [];
    _activeIndex = -1;
    _totalCount = 0;
    _nextFromMessageId = 0;
    _loading = false;
    _loadingMore = false;
    _filter = ChatSearchFilter.all;
    _committedSender = null;
    _dateHasMessages.clear();
    _dateProbesInFlight.clear();
    textController.clear();
    focusNode.unfocus();
    notifyListeners();
  }

  void updateQuery(String value) {
    if (_disposed) return;
    _query = value;
    _restart();
  }

  /// Narrows the search to one kind of message, keeping whatever is typed.
  void setFilter(ChatSearchFilter filter) {
    if (_disposed || filter == _filter) return;
    _filter = filter;
    _restart();
  }

  /// Whether [date] (local day) holds any message, for the date-jump picker's
  /// selectable-day predicate.
  ///
  /// Returns a [DateDayProbe], never a bool: the answer is tri-state because
  /// it decides whether the picker renders a day tappable.
  /// - [DateDayProbe.hasMessages] — the day-boundary anchor settled on a
  ///   message inside the day: the day provably has messages.
  /// - [DateDayProbe.empty] — the anchor settled on a message from before the
  ///   day: the day provably has none.
  /// - [DateDayProbe.unresolved] — the anchor could not settle: an error
  ///   (NOT_FOUND included), a non-message answer, or a closed session.
  ///   TDLib answers `getChatMessageByDate` with a null message (which reaches
  ///   the client as error 404) both for days that provably hold nothing and
  ///   for any date it cannot yet settle a message at or before — an earlier
  ///   day whose history is not loaded is exactly such a date. An unresolved
  ///   answer is therefore never proof, is never cached, and never enables a
  ///   day: the picker keeps the day grey and retries later, and old history
  ///   progressively becomes tappable as those retries settle.
  ///
  /// This is a single anchor query, not the full backward walk
  /// [ChatMessageSearchController.messageAtDate] performs after a confirm.
  /// Settled answers are cached for the rest of the session, so reopening the
  /// picker does not re-probe a month it already proved.
  Future<DateDayProbe> probeDayMessages(DateTime date) async {
    final dayStart =
        DateTime(date.year, date.month, date.day).millisecondsSinceEpoch ~/
        1000;
    if (_disposed || !_active) return DateDayProbe.unresolved;
    final cached = _dateHasMessages[dayStart];
    if (cached != null) {
      return cached ? DateDayProbe.hasMessages : DateDayProbe.empty;
    }
    final pending = _dateProbesInFlight[dayStart];
    if (pending != null) return pending;
    final probe = _registerDateProbe(dayStart, _probeDayMessages(dayStart));
    _dateProbesInFlight[dayStart] = probe;
    return probe;
  }

  /// Marks [probe] as the in-flight query for [dayStart] and returns it, so
  /// the awaiting caller still sees the value while the map owns the future.
  Future<DateDayProbe> _registerDateProbe(
    int dayStart,
    Future<DateDayProbe> probe,
  ) => probe;

  Future<DateDayProbe> _probeDayMessages(int dayStart) async {
    final dayEnd = dayStart + 86400;
    DateDayProbe answer;
    try {
      final response = await _client.query({
        '@type': 'getChatMessageByDate',
        'chat_id': chatId,
        'date': dayEnd - 1,
      });
      // The anchor is the latest message at or before the day's last second:
      // inside the day means the day has messages; before the day means the
      // day provably has none. A non-message answer proves nothing.
      final parsed = TDParse.message(response);
      answer = parsed == null
          ? DateDayProbe.unresolved
          : (parsed.date >= dayStart
                ? DateDayProbe.hasMessages
                : DateDayProbe.empty);
    } catch (_) {
      // NOT_FOUND proves nothing: TDLib answers it both for days that
      // provably hold nothing and for any date it cannot settle a message at
      // or before — history not loaded, a channel difference in flight, a
      // page of only unusable messages. The answer stays unresolved, is
      // never cached, and the picker retries it.
      answer = DateDayProbe.unresolved;
    }
    // The removed entry's future is the very probe completing here; it is
    // ignored rather than awaited — this method already returned its value.
    _dateProbesInFlight.remove(dayStart)?.ignore();
    if (answer != DateDayProbe.unresolved && !_disposed && _active) {
      _dateHasMessages[dayStart] = answer == DateDayProbe.hasMessages;
    }
    return answer;
  }

  /// The first message sent on [date] (local-time day bounds `[dayStart, dayEnd)`),
  /// as far as the history walk could prove it.
  ///
  /// This is the `date:` jump. TDLib's `getChatMessageByDate` answers "the
  /// latest message sent no later than the timestamp", so `dayEnd - 1` (the
  /// last second of [date], `23:59:59` local) is queried first:
  /// - If the anchor is outside `[dayStart, dayEnd)` (e.g. an older message
  ///   from a previous day, or a `dayEnd` next-midnight message), the picked
  ///   day has no messages and [DateLookupResult.emptyDay] is set. A success
  ///   response that is not a message is unresolved, not evidence of an
  ///   empty day, and so is an errored query — NOT_FOUND included: TDLib
  ///   answers it for any date it cannot settle a message at or before,
  ///   which an earlier day whose history is not loaded can be.
  /// - Otherwise `getChatHistory` pages backwards from the anchor while
  ///   messages remain in `[dayStart, dayEnd)`, tracking the earliest message
  ///   on [date] so a multi-message day lands on its first message rather than
  ///   its last.
  ///
  /// `getChatHistory`'s `from_message_id` is an inclusive upper bound, its
  /// `offset` must be non-positive (TDLib answers a positive offset with
  /// `400 Parameter offset must be non-positive`), and the id itself must be a
  /// real TDLib message id: server ids are packed as `server_id << 20`, and
  /// `MessageId::is_valid` rejects every other low-bit pattern, so a derived id
  /// such as `anchor.id - 1` — which sets the low type bits — is answered with
  /// `400 Invalid value of parameter from_message_id specified`. The walk
  /// therefore never does arithmetic on ids: its cursor is always an id TDLib
  /// itself returned, starting at the anchor and then following each page's
  /// oldest message, with `offset` kept at `0`. The page echoes the cursor's
  /// own message (inclusive upper bound); that echo is skipped when scoring.
  ///
  /// The walk must prove that nothing earlier in the day exists: it succeeds
  /// only on a message older than the day, an empty history page, or the
  /// smallest possible server message id. A short cursor-only page is not
  /// proof of exhaustion. A page that returns only
  /// newer messages (ignoring the inclusive bound), a page with no usable
  /// message, or a transport error leaves the day unresolved:
  /// [DateLookupResult.message] is null and [DateLookupResult.emptyDay] is
  /// false. A short page that does move backwards proves nothing about what
  /// lies before it — TDLib chooses its own page length — so the walk
  /// continues from its oldest message. There is deliberately no fixed page
  /// budget: a busy day is walked to its actual first message, and a cut-off
  /// walk is reported as unresolved instead of returning a mid-day message.
  /// The one deliberate exception is the stall budget (see
  /// [DateLookupResult.anchorFallback]): a day whose in-range anchor proved it
  /// has messages never fails closed when the walk exhausts its retries — it
  /// lands on the anchor instead, because the day is exactly where the user
  /// asked to go.
  ///
  /// `current` is false when the lookup was superseded — closed search
  /// session, disposal, a results restart, or a newer pick — and the caller
  /// must drop the answer without toasting: a mounted context and a live
  /// controller cannot tell a stale response from a current one, ownership is
  /// checked at every await seam here.
  Future<DateLookupResult> messageAtDate(DateTime date) async {
    if (_disposed || !_active) {
      return (
        current: false,
        emptyDay: false,
        message: null,
        anchorFallback: false,
      );
    }
    final dayStart =
        DateTime(date.year, date.month, date.day).millisecondsSinceEpoch ~/
        1000;
    final dayEnd =
        DateTime(date.year, date.month, date.day + 1).millisecondsSinceEpoch ~/
        1000;
    final pick = ++_datePickId;
    final runIdAtStart = _runId;
    final sessionAtStart = _sessionId;
    bool isStillCurrent() =>
        !_disposed &&
        _active &&
        _sessionId == sessionAtStart &&
        pick == _datePickId &&
        _runId == runIdAtStart;
    bool inPickedDay(ChatMessage message) =>
        message.date >= dayStart && message.date < dayEnd;
    DateLookupResult superseded() =>
        (current: false, emptyDay: false, message: null, anchorFallback: false);
    DateLookupResult unresolved() =>
        (current: true, emptyDay: false, message: null, anchorFallback: false);
    DateLookupResult emptyDay() =>
        (current: true, emptyDay: true, message: null, anchorFallback: false);
    DateLookupResult found(ChatMessage message) => (
      current: true,
      emptyDay: false,
      message: message,
      anchorFallback: false,
    );
    // The predicate proved this day has messages, so the jump must not fail
    // closed: the anchor (the day's latest message) is returned and
    // [DateLookupResult.anchorFallback] reports the compromise.
    DateLookupResult anchored(ChatMessage anchor) =>
        (current: true, emptyDay: false, message: anchor, anchorFallback: true);

    // The anchor query for an old date can 404 while TDLib has not loaded
    // that region yet — but the query itself loads history as a side effect,
    // so a bounded retry can settle where the first attempt could not. The
    // budget is small and fixed: never an open-ended loop.
    const maxAnchorAttempts = 4;
    const anchorRetryDelay = Duration(milliseconds: 300);
    ChatMessage? anchor;
    for (var attempt = 0; attempt < maxAnchorAttempts; attempt++) {
      if (!isStillCurrent()) return superseded();
      Map<String, dynamic> response;
      try {
        response = await _client.query({
          '@type': 'getChatMessageByDate',
          'chat_id': chatId,
          'date': dayEnd - 1,
        });
      } catch (_) {
        if (!isStillCurrent()) return superseded();
        if (attempt + 1 >= maxAnchorAttempts) return unresolved();
        // Wait for the background load the failed query triggered instead of
        // hammering the same anchor in a tight loop.
        await Future<void>.delayed(anchorRetryDelay);
        if (!isStillCurrent()) return superseded();
        continue;
      }
      if (!isStillCurrent()) return superseded();
      final parsed = TDParse.message(response);
      if (parsed == null) {
        // A success response that is not a message proves nothing about the
        // day; only the day-boundary anchor itself can prove it empty.
        return unresolved();
      }
      if (!inPickedDay(parsed)) {
        // The anchor is outside the picked day: that day provably has no
        // messages, which is different from a failed walk.
        return emptyDay();
      }
      anchor = parsed;
      break;
    }
    if (anchor == null) return unresolved(); // every non-break path returns

    var earliest = anchor;
    // The cursor is always a message id TDLib returned — the anchor first,
    // then each page's oldest message. Server ids are packed as
    // `server_id << 20`; deriving an id (`anchor.id - 1`) would set the low
    // type bits and TDLib rejects it with `400 Invalid value of parameter
    // from_message_id specified`. `from_message_id` is inclusive, so the page
    // starts with the cursor's own message; `offset` stays 0 (it must be
    // non-positive).
    var cursor = anchor.id;
    // A page that does not move the cursor backwards is retried this many
    // times in total before the walk gives up on proving the day's first
    // message: TDLib may return fewer messages than requested — even only
    // the cursor's own message — while it loads the older ones in the
    // background, and old history can need several load rounds before a page
    // starts moving. Each retry waits [stallRetryDelay] so the TDLib load has
    // time to land instead of burning the budget in a tight loop; when the
    // budget is finally exhausted the walk falls back to the anchor (see
    // [DateLookupResult.anchorFallback]) rather than failing the jump for a
    // day the in-range anchor already proved has messages.
    var attempts = 0;
    const maxAttemptsPerCursor = 16;
    const stallRetryDelay = Duration(milliseconds: 120);
    // The smallest server message id: no chat can hold an older message, so
    // a page that returns it proves nothing precedes it.
    const firstServerMessageId = 1 << 20;
    const pageLimit = 100;
    // Walk backwards until the day boundary is proven: a message older than
    // the picked day, an empty page, or the smallest server message id —
    // the only signs that nothing older exists. A short or cursor-only page
    // proves nothing: TDLib chooses the page length for performance.
    // `earliest` is reported only after such proof.
    while (cursor > 0) {
      final Map<String, dynamic> history;
      try {
        history = await _client.query({
          '@type': 'getChatHistory',
          'chat_id': chatId,
          'from_message_id': cursor,
          'offset': 0,
          'limit': pageLimit,
          'only_local': false,
        });
      } catch (_) {
        // Transport failure mid-walk: the day boundary was never proven.
        if (!isStillCurrent()) return superseded();
        return unresolved();
      }
      if (!isStillCurrent()) return superseded();
      final rawMessages = history.objects('messages');
      if (rawMessages == null) {
        // A response without a message list is malformed, not proof that the
        // chat's history ended here.
        return unresolved();
      }
      if (rawMessages.isEmpty) {
        // Nothing at or before the cursor exists — the walk is complete.
        return found(earliest);
      }
      // The page is newest→oldest and bounded by the cursor. Only ids
      // strictly below it are older messages; the cursor's own message was
      // already scored (the anchor on the first page, the previous page's
      // oldest after that).
      int? oldestOlderId;
      int? oldestAnyId;
      var reachedBeforeDay = false;
      for (final raw in rawMessages) {
        final msg = TDParse.message(raw);
        if (msg == null) continue;
        if (oldestAnyId == null || msg.id < oldestAnyId) {
          oldestAnyId = msg.id;
        }
        if (msg.id == cursor) continue;
        if (msg.id > cursor) continue; // ignores the inclusive bound
        if (oldestOlderId == null || msg.id < oldestOlderId) {
          oldestOlderId = msg.id;
        }
        if (msg.date < dayStart) {
          reachedBeforeDay = true;
          continue;
        }
        if (inPickedDay(msg)) {
          if (msg.date < earliest.date ||
              (msg.date == earliest.date && msg.id < earliest.id)) {
            earliest = msg;
          }
        }
      }
      final step =
          reachedBeforeDay ||
              // Server message ids start at 1: reaching it means nothing
              // older can exist in this chat, whatever the page length.
              oldestAnyId == firstServerMessageId
          ? _DateHistoryStep.proved
          : oldestOlderId == null
          // Nothing strictly older came back. TDLib chooses its own page
          // length for performance, so neither a short page nor an echoed
          // cursor proves that the chat's history ends there: the same cursor
          // is retried a bounded number of times, and if the page still does
          // not move backwards the walk fails closed instead of presenting a
          // mid-day message as the day's first.
          ? _DateHistoryStep.stalled
          : _DateHistoryStep.advanced;
      switch (step) {
        case _DateHistoryStep.proved:
          return found(earliest);
        case _DateHistoryStep.stalled:
          attempts++;
          if (attempts < maxAttemptsPerCursor) {
            // Await the TDLib load behind the stall instead of hammering the
            // same cursor in a tight loop: the delay is what turns retries
            // into load rounds.
            await Future<void>.delayed(stallRetryDelay);
            if (!isStillCurrent()) return superseded();
            continue;
          }
          // The budget is exhausted. The day was proven to have messages —
          // the anchor sits inside it — so failing closed would only
          // produce a "jump failed" toast for a day the user was told they
          // could jump to. Landing on the anchor (the day's latest message)
          // is the correct compromise: the jump stays inside the picked day,
          // and the fallback is reported rather than mistaken for a proven
          // first message.
          debugPrint(
            'chat date jump: day ${DateTime.fromMillisecondsSinceEpoch(dayStart * 1000).toIso8601String()} walk stalled after '
            '$maxAttemptsPerCursor attempts at the same cursor; '
            'landing on the day anchor message',
          );
          return anchored(anchor);
        case _DateHistoryStep.advanced:
          cursor = oldestOlderId!;
          attempts = 0;
      }
    }
    // The cursor left the id space without an end-of-history page.
    return unresolved();
  }

  /// Drops the current results and queues a fresh first page. Hits from the
  /// previous query or filter describe a different set, so they are discarded
  /// rather than filtered down.
  void _restart() {
    _cancelRun();
    _results = const [];
    _activeIndex = -1;
    _totalCount = 0;
    _nextFromMessageId = 0;
    _loadingMore = false;
    _loading = false;
    if (hasSearch) {
      final runId = _runId;
      _debounce = Timer(
        _debounceDelay,
        () => _runFirstPage(_query.trim(), runId),
      );
    }
    notifyListeners();
  }

  /// Drops the sender filter picked from the From chip.
  void clearSender() {
    if (_disposed || _committedSender == null) return;
    _committedSender = null;
    _restart();
  }

  void clear() {
    if (_disposed) return;
    textController.clear();
    updateQuery('');
    focusNode.requestFocus();
  }

  /// Moves the cursor to [index] and announces the hit. Out-of-range indexes
  /// are ignored so callers can step without bounds-checking twice.
  void selectIndex(int index, {bool automatic = false}) {
    if (_disposed || index < 0 || index >= _results.length) return;
    _activeIndex = index;
    notifyListeners();
    onActivateResult?.call(_results[index], automatic: automatic);
  }

  void selectResult(ChatMessage message) {
    final index = _results.indexWhere((result) => result.id == message.id);
    if (index >= 0) selectIndex(index);
  }

  /// Steps one hit further back in time, loading the next page first when the
  /// cursor is sitting on the oldest loaded hit.
  Future<void> stepOlder() async {
    if (_disposed || _results.isEmpty) return;
    if (_activeIndex + 1 >= _results.length) {
      if (!hasMore) return;
      await loadMore();
      if (_disposed || _activeIndex + 1 >= _results.length) return;
    }
    selectIndex(_activeIndex + 1);
  }

  void stepNewer() {
    if (_disposed || _activeIndex <= 0) return;
    selectIndex(_activeIndex - 1);
  }

  Future<void> loadMore() async {
    if (_disposed || _loadingMore || !hasMore || !hasSearch) return;
    final trimmed = _query.trim();
    final runId = _runId;
    _loadingMore = true;
    notifyListeners();
    final page = await _fetchPage(trimmed, from: _nextFromMessageId);
    if (_disposed || runId != _runId) return;
    _loadingMore = false;
    if (page == null) {
      notifyListeners();
      return;
    }
    _appendPage(page, runId: runId);
  }

  Future<void> _runFirstPage(String trimmed, int runId) async {
    if (_disposed || runId != _runId) return;
    _loading = true;
    notifyListeners();
    final page = await _fetchPage(trimmed, from: 0);
    if (_disposed || runId != _runId) return;
    _loading = false;
    if (page == null) {
      notifyListeners();
      return;
    }
    _appendPage(page, runId: runId, activateFirst: true);
  }

  void _appendPage(
    _SearchPage page, {
    required int runId,
    bool activateFirst = false,
  }) {
    final known = {for (final result in _results) result.id};
    final merged = <ChatMessage>[
      ..._results,
      ...page.messages.where((message) => known.add(message.id)),
    ];
    final grew = merged.length > _results.length;
    _results = List<ChatMessage>.unmodifiable(merged);
    _totalCount = page.totalCount;
    // Keep the cursor only while it moved: a stalled or repeating page would
    // otherwise be paged forever. A client-filtered scan may add no match on a
    // page whose cursor did advance (the matches sit on a later page).
    final cursorAdvanced =
        page.nextFromMessageId != 0 &&
        page.nextFromMessageId != _nextFromMessageId;
    _nextFromMessageId = cursorAdvanced && (grew || _filtersKindOnClient)
        ? page.nextFromMessageId
        : 0;
    notifyListeners();
    unawaited(_hydrateSenders(page.messages, runId));
    // Typing lands on the newest hit so the transcript follows the query
    // without a second gesture; later pages never move the cursor.
    if (activateFirst && autoActivateFirstResult && _results.isNotEmpty) {
      selectIndex(0, automatic: true);
    }
  }

  /// Whether the kind filter has to run on the client: TDLib forwards a
  /// sender plus a media filter to the server, which rejects the combination
  /// with `INPUT_FILTER_INVALID` (official clients never send both). The
  /// sender's messages are fetched unfiltered and narrowed here instead.
  bool get _filtersKindOnClient =>
      _committedSender != null && _filter != ChatSearchFilter.all;

  /// How many server pages one client-side kind scan may walk. Enough for a
  /// busy sender's recent history without ever looping over a huge chat.
  static const int _clientFilterScanPages = 20;
  static const int _clientFilterPageSize = 100;

  Future<_SearchPage?> _fetchPage(String query, {required int from}) async {
    if (!_filtersKindOnClient) {
      return _requestPage(query, from: from, requestFilter: _filter);
    }
    final run = _runId;
    final matched = <ChatMessage>[];
    var cursor = from;
    var next = 0;
    for (var scanned = 0; scanned < _clientFilterScanPages; scanned++) {
      final page = await _requestPage(
        query,
        from: cursor,
        requestFilter: ChatSearchFilter.all,
        limit: _clientFilterPageSize,
      );
      if (_disposed || run != _runId) return null;
      if (page == null) {
        if (matched.isEmpty && scanned == 0) return null;
        return _SearchPage(
          messages: List<ChatMessage>.unmodifiable(matched),
          totalCount: matched.length,
          nextFromMessageId: next,
        );
      }
      matched.addAll(page.messages.where(_filter.matches));
      next = page.nextFromMessageId;
      if (matched.isNotEmpty || next == 0) break;
      cursor = next;
    }
    return _SearchPage(
      messages: List<ChatMessage>.unmodifiable(matched),
      totalCount: matched.length,
      nextFromMessageId: next,
    );
  }

  Future<_SearchPage?> _requestPage(
    String query, {
    required int from,
    required ChatSearchFilter requestFilter,
    int limit = _pageSize,
  }) async {
    final sender = _committedSender;
    final dates = MessageDateQuery.parse(query);
    final tdFilter = requestFilter.tdlibFilter;
    final run = _runId;
    var fromMessageId = from;
    try {
      if (dates.emptyRange) return null;
      if (fromMessageId == 0 && dates.maxDate != 0) {
        final anchor = await _client.query({
          '@type': 'getChatMessageByDate',
          'chat_id': chatId,
          'date': dates.maxDate,
        });
        fromMessageId = anchor.int64('id') ?? 0;
        if (_disposed || run != _runId || fromMessageId == 0) return null;
      }
      final response = await _client.query({
        '@type': 'searchChatMessages',
        'chat_id': chatId,
        'query': dates.text,
        'sender_id': sender == null
            ? null
            : {
                '@type': sender.isChat
                    ? 'messageSenderChat'
                    : 'messageSenderUser',
                sender.isChat ? 'chat_id' : 'user_id': sender.userId,
              },
        'from_message_id': fromMessageId,
        'offset': 0,
        'limit': limit,
        'filter': {'@type': tdFilter},
      });
      final raw =
          response.objects('messages') ?? const <Map<String, dynamic>>[];
      final messages = raw
          .where((row) => dates.contains(row.integer('date')))
          .map(TDParse.message)
          .whereType<ChatMessage>()
          .where((message) => !message.isService)
          .toList(growable: false);
      // A zero cursor means TDLib reached the beginning of the chat. Without
      // one, the oldest message in the page is the only usable cursor, and a
      // short page is the only proof that paging is done.
      final nextFromMessageId =
          response.int64('next_from_message_id') ??
          (raw.length < limit
              ? 0
              : (raw.lastOrNull?.integer('id') ??
                    (messages.lastOrNull?.id ?? 0)));
      return _SearchPage(
        messages: messages,
        totalCount: dates.bounded
            ? messages.length
            : response.integer('total_count') ?? messages.length,
        nextFromMessageId:
            dates.minDate > 0 &&
                raw.any((row) => (row.integer('date') ?? 0) < dates.minDate)
            ? 0
            : nextFromMessageId,
      );
    } catch (_) {
      return null;
    }
  }

  /// Search hits arrive without a resolved sender, so a group would otherwise
  /// attribute every row to the chat itself. Every hit names its author —
  /// including our own outgoing messages, which a result row still attributes
  /// to a person — so a custom title (sender_tag / author_signature) never
  /// stands in for the sender's name.
  Future<void> _hydrateSenders(List<ChatMessage> batch, int runId) async {
    var changed = false;
    for (final message in batch) {
      if (_disposed || runId != _runId) return;
      final senderId = message.senderId;
      if (senderId == null || senderId == 0) continue;
      if (message.senderName != null && message.senderPhoto != null) continue;
      var sender = _senders[senderId];
      if (sender == null) {
        sender = await _resolveSender(senderId);
        if (_disposed || runId != _runId) return;
        if (sender == null) continue;
        _senders[senderId] = sender;
      }
      message.senderName ??= sender.name;
      message.senderPhoto ??= sender.photo;
      changed = true;
    }
    if (changed && !_disposed && runId == _runId) notifyListeners();
  }

  Future<_SearchSender?> _resolveSender(int senderId) async {
    try {
      if (senderId > 0) {
        final user = await _client.query({
          '@type': 'getUser',
          'user_id': senderId,
        });
        return _SearchSender(
          name: TDParse.userName(user),
          photo: TDParse.smallPhoto(user.obj('profile_photo')),
        );
      }
      final chat = await _client.query({
        '@type': 'getChat',
        'chat_id': senderId,
      });
      final title = chat.str('title')?.trim();
      // An untitled sender chat keeps the row's own peer-title fallback rather
      // than showing a placeholder name.
      if (title == null || title.isEmpty) return null;
      return _SearchSender(
        name: title,
        photo: TDParse.smallPhoto(chat.obj('photo')),
      );
    } catch (_) {
      return null;
    }
  }

  /// Invalidates every in-flight page so a stale response can never repopulate
  /// the list behind a newer query.
  void _cancelRun() {
    _debounce?.cancel();
    _debounce = null;
    _runId++;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelRun();
    textController.dispose();
    focusNode.dispose();
    super.dispose();
  }
}

/// The sender picked from the From picker.
class _SearchSenderFilter {
  const _SearchSenderFilter({
    required this.userId,
    required this.name,
    this.isChat = false,
  });

  final int userId;
  final String name;
  final bool isChat;
}

class _SearchPage {
  const _SearchPage({
    required this.messages,
    required this.totalCount,
    required this.nextFromMessageId,
  });

  final List<ChatMessage> messages;
  final int totalCount;
  final int nextFromMessageId;
}
