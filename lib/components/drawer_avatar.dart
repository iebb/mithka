import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/theme_controller.dart';
import 'app_interactive_surface.dart';
import 'drawer_controller.dart';
import 'photo_avatar.dart';

/// Avatar shortcut shared by the secondary tab headers.
class DrawerAvatar extends StatefulWidget {
  const DrawerAvatar({super.key});

  @override
  State<DrawerAvatar> createState() => _DrawerAvatarState();
}

class _DrawerAvatarState extends State<DrawerAvatar> {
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
  Widget build(BuildContext context) => AppInteractiveSurface(
    semanticLabel: _meName.l10n(context),
    onTap: () => context.read<DrawerController>().open(),
    borderRadius: BorderRadius.circular(17),
    child: Padding(
      padding: EdgeInsets.all(
        context.watch<ThemeController>().hideBottomBar ? 5 : 0,
      ),
      child: PhotoAvatar(title: _meName, photo: _mePhoto, size: 34),
    ),
  );
}
