import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/tdlib/td_client.dart';

void main() {
  group('new account slot', () {
    test('comes after the highest slot in use', () {
      expect(
        nextFreeAccountSlot(inUse: {0, 1, 3}, hasLeftoverData: (_) => false),
        4,
      );
    });

    test('starts at 0 when nothing is in use and slot 0 is clean', () {
      expect(nextFreeAccountSlot(inUse: {}, hasLeftoverData: (_) => false), 0);
    });

    test('skips a removed account whose data is still on disk', () {
      // Slot 2 was removed, but its delete never ran, so its signed-in
      // database is still there. A new login must not open it.
      expect(
        nextFreeAccountSlot(
          inUse: {0, 1},
          hasLeftoverData: (slot) => slot == 2 || slot == 3,
        ),
        4,
      );
    });

    test('does not reuse slot 0 when its binlog is left behind', () {
      expect(
        nextFreeAccountSlot(inUse: {}, hasLeftoverData: (slot) => slot == 0),
        1,
      );
    });

    test('lease book reports slots with pending cleanup as held', () {
      final book = TdAccountLeaseBook()..retain(5);
      expect(book.requestClose(5), isFalse);
      expect(book.requestDelete(5), isFalse);
      expect(book.heldSlots, {5});

      book.release(5);
      expect(book.heldSlots, isEmpty);
    });
  });
}
