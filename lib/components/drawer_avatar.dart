import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'drawer_controller.dart';
import 'root_tab_header.dart';

/// Avatar shortcut shared by the secondary tab headers. It uses the exact
/// same [RootTabAvatar] footprint as the home header, so the top bar stays
/// put when a reader switches tabs.
class DrawerAvatar extends StatefulWidget {
  const DrawerAvatar({super.key});

  @override
  State<DrawerAvatar> createState() => _DrawerAvatarState();
}

class _DrawerAvatarState extends State<DrawerAvatar> {
  // Contacts keeps the pre-resize 34pt artwork inside the shared 44pt hit
  // target; desktop keeps its own header metric.
  static const double _contactsAvatarSize = 34;

  String _meName = AppStringKeys.chatMeLabel;
  TdFileRef? _mePhoto;

  @override
  void initState() {
    super.initState();
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      if (!mounted) return;
      setState(() {
        final name = TDParse.userName(me);
        if (name.isNotEmpty) _meName = name;
        _mePhoto = TDParse.smallPhoto(me.obj('profile_photo'));
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => RootTabAvatar(
    title: _meName.l10n(context),
    photo: _mePhoto,
    semanticLabel: _meName.l10n(context),
    avatarSize: isTouchTargetPlatform() ? _contactsAvatarSize : null,
    onTap: () => context.read<DrawerController>().open(),
  );
}
