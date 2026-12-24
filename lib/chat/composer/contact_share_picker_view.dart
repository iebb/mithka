import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/confirm_dialog.dart';
import '../../components/desktop_affordances.dart';
import '../../components/empty_state.dart';
import '../../components/photo_avatar.dart';
import '../../components/ui_components.dart';
import '../../contacts/contact_users.dart';
import '../../platform/adaptive_platform.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';

class ContactSharePickerView extends StatefulWidget {
  const ContactSharePickerView({
    super.key,
    this.showBackButton = true,
    this.onClose,
    this.onSelect,
  });

  final bool showBackButton;
  final FutureOr<void> Function()? onClose;
  final FutureOr<void> Function(MessageContactCard contact)? onSelect;

  @override
  State<ContactSharePickerView> createState() => _ContactSharePickerViewState();
}

class _ContactSharePickerViewState extends State<ContactSharePickerView> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<_ShareContact> _contacts = const [];
  bool _loading = true;
  bool _failed = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(_rebuild);
    unawaited(_load());
  }

  @override
  void dispose() {
    _search
      ..removeListener(_rebuild)
      ..dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _close() {
    final callback = widget.onClose;
    if (callback != null) {
      unawaited(Future<void>.sync(callback));
      return;
    }
    Navigator.of(context).pop();
  }

  /// A shared contact hands over someone's phone number, so one click on a
  /// list row is not enough to send it.
  Future<void> _select(MessageContactCard contact) async {
    if (_asking) return;
    _asking = true;
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.contactShareConfirmTitle, {
        'value1': contact.displayName,
      }),
      message: AppStrings.t(AppStringKeys.contactShareConfirmMessage, {
        'value1': TDParse.formatPhone(contact.phoneNumber),
      }),
      confirmText: AppStrings.t(AppStringKeys.contactShareConfirmAction),
    );
    _asking = false;
    if (!confirmed || !mounted) return;
    final callback = widget.onSelect;
    if (callback != null) {
      unawaited(Future<void>.sync(() => callback(contact)));
      return;
    }
    Navigator.of(context).pop(contact);
  }

  Future<void> _load() async {
    final loaded = <_ShareContact>[];
    if (_failed) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    var failed = false;
    try {
      for (final (id, user) in await fetchContactUsers(TdClient.shared)) {
        final phone = user.str('phone_number') ?? '';
        if (phone.trim().isEmpty) continue;
        loaded.add(
          _ShareContact(
            card: MessageContactCard(
              phoneNumber: phone,
              firstName: user.str('first_name') ?? '',
              lastName: user.str('last_name') ?? '',
              vcard: '',
              userId: id,
            ),
            photo: TDParse.smallPhoto(user.obj('profile_photo')),
          ),
        );
      }
      loaded.sort(
        (a, b) => a.card.displayName.toLowerCase().compareTo(
          b.card.displayName.toLowerCase(),
        ),
      );
    } catch (error) {
      debugPrint('Loading contacts failed: $error');
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _contacts = loaded;
      _failed = failed;
      _loading = false;
    });
  }

  List<_ShareContact> get _visible {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _contacts;
    return _contacts
        .where(
          (contact) =>
              contact.card.displayName.toLowerCase().contains(query) ||
              contact.card.phoneNumber.toLowerCase().contains(query),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final visible = _visible;
    return Scaffold(
      backgroundColor: c.groupedBackground,
      body: Column(
        children: [
          NavHeader(
            title: AppStringKeys.contactShareTitle,
            onBack: widget.showBackButton ? _close : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: c.searchFill,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Row(
                children: [
                  AppIcon(
                    HeroAppIcons.magnifyingGlass,
                    size: 17,
                    color: c.textTertiary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: TextField(
                      controller: _search,
                      focusNode: _searchFocus,
                      autofocus: isDesktopTargetPlatform(),
                      decoration: InputDecoration.collapsed(
                        hintText: AppStringKeys.contactShareSearch.l10n(
                          context,
                        ),
                      ),
                      style: TextStyle(fontSize: 15, color: c.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: AppActivityIndicator(size: 24))
                : _failed
                ? AppEmptyState.failed(onRetry: _load)
                : visible.isEmpty
                ? Center(
                    child: Text(
                      AppStringKeys.contactShareEmpty.l10n(context),
                      style: TextStyle(fontSize: 14, color: c.textSecondary),
                    ),
                  )
                : ResultsUnderField(
                    field: _searchFocus,
                    child: ListView.separated(
                      padding: const EdgeInsets.only(bottom: 18),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) =>
                          const InsetDivider(leadingInset: 70),
                      itemBuilder: (context, index) {
                        final contact = visible[index];
                        final phone = TDParse.formatPhone(
                          contact.card.phoneNumber,
                        );
                        return AppInteractiveSurface(
                          key: ValueKey('shareContact-${contact.card.userId}'),
                          semanticLabel: contact.card.displayName,
                          onTap: () => _select(contact.card),
                          child: Container(
                            height: AppMetric.rowExtentFor(
                              context,
                              base: 64,
                              lines: const [15, 13],
                            ),
                            color: c.card,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: [
                                PhotoAvatar(
                                  title: contact.card.displayName,
                                  photo: contact.photo,
                                  size: 44,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        contact.card.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      // A contact saved without a name is
                                      // already titled by its number.
                                      if (phone !=
                                          contact.card.displayName) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          phone,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: c.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                AppIcon(
                                  HeroAppIcons.paperPlane,
                                  size: 18,
                                  color: AppTheme.brand,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ShareContact {
  const _ShareContact({required this.card, this.photo});

  final MessageContactCard card;
  final TdFileRef? photo;
}
