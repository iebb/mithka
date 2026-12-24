import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/l10n/byte_text.dart';
import 'package:mithka/tdlib/td_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppStrings.ensureLoaded(const Locale('en'));
    AppStrings.setLocale(const Locale('en'));
  });

  String save(Object error) =>
      AppStrings.t(AppStringKeys.chatSaveFailed, {'value1': error});

  test('a message keeps what helps and drops codes and internals', () {
    expect(
      save(TdError({'code': 400, 'message': 'Not enough rights to save'})),
      'Save failed: Not enough rights to save',
    );
    expect(
      save(TdError({'code': 400, 'message': 'CHAT_ADMIN_REQUIRED'})),
      'Save failed',
    );
    expect(save(StateError('no client')), 'Save failed');
    // Ordinary text is still filled in as it is.
    expect(save('disk full'), 'Save failed: disk full');
  });

  test('sizes share one format', () {
    expect(formatByteSize(0), '0 B');
    expect(formatByteSize(1536), '1.5 KB');
    expect(formatByteSize(482133), '471 KB');
    expect(formatByteSize(1048575), '1.0 MB');
  });
}
