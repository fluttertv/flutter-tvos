// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Drift detection between the semantic key groups and the engine.
//
// `TvKeys` claims to list the keys the native plugin actually sends. The only
// thing that makes that a claim rather than a hope is this file: the logical
// ids below are copied from `_KeyEncodingForLogicalName` in
// `engine/src/flutter/shell/platform/darwin/ios/framework/Source/FlutterTvRemotePlugin.mm`,
// where a native XCTest pins the same numbers. Teaching the plugin a new key
// without grouping it, or grouping a key the plugin cannot send, fails here.

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/src/rcu/tv_keys.dart';

/// Every logical id the plugin's encoding table can produce, against the key
/// a correctly-decoded message surfaces as.
///
/// Escape is deliberately absent. The table used to carry a row for it, and
/// nothing could reach that row: no press type produces the name, and every
/// other caller passes a literal. It was the only place in the plugin tying
/// Menu to Escape, which is where the claim that an older engine sends Escape
/// for Menu came from. Both rows are gone.
const Map<int, String> kEngineLogicalIds = <int, String>{
  0x00100000304: 'arrowUp',
  0x00100000301: 'arrowDown',
  0x00100000302: 'arrowLeft',
  0x00100000303: 'arrowRight',
  0x0010000000D: 'enter (both the "enter" and "select" names)',
  0x00100000308: 'pageUp',
  0x00100000307: 'pageDown',
  0x00100000A05: 'mediaPlayPause',
  0x00100000A07: 'mediaStop',
  0x00100000D31: 'mediaRewind',
  0x00100000D2C: 'mediaFastForward',
  0x00100000D2F: 'mediaPlay',
  0x00100000D2E: 'mediaPause',
  0x00100001005: 'goBack (the "menu" name)',
};

void main() {
  final Set<LogicalKeyboardKey> allGrouped = <LogicalKeyboardKey>{
    ...TvKeys.directional,
    ...TvKeys.select,
    ...TvKeys.back,
    ...TvKeys.playToggle,
    ...TvKeys.transport,
    ...TvKeys.paging,
  };

  group('TvKeys against the engine encoding table', () {
    test('every grouped key is one the plugin can send', () {
      for (final LogicalKeyboardKey key in allGrouped) {
        expect(kEngineLogicalIds.containsKey(key.keyId), isTrue,
            reason: 'no engine encoding produces ${key.debugName} '
                '(0x${key.keyId.toRadixString(16)})');
      }
    });

    test('every key the plugin can send is grouped', () {
      final Set<int> groupedIds =
          allGrouped.map((LogicalKeyboardKey k) => k.keyId).toSet();
      for (final MapEntry<int, String> entry in kEngineLogicalIds.entries) {
        expect(groupedIds, contains(entry.key),
            reason: 'the plugin sends ${entry.value} and no group claims it');
      }
    });

    test('select is enter, and never LogicalKeyboardKey.select', () {
      // The plugin resolves both of its own names, "enter" and "select", to
      // enter's codes. A group holding LogicalKeyboardKey.select would read
      // perfectly and never match a key.
      //
      // Note which way round the platforms sit, because the dartdoc had it
      // backwards: Android TV's OK is KEYCODE_DPAD_CENTER, which Flutter's
      // Android binding encodes as LogicalKeyboardKey.select
      // (keyboard_maps.g.dart, `23: LogicalKeyboardKey.select`). So `enter` is
      // what the Darwin pipeline produces, not what Android activates with, and
      // this group is the one that does not serve both fleets.
      expect(TvKeys.select, <LogicalKeyboardKey>{LogicalKeyboardKey.enter});
      expect(allGrouped, isNot(contains(LogicalKeyboardKey.select)));
    });

    test('back is goBack alone', () {
      // Menu is Android TV's Back, not Escape, so one binding serves both
      // platforms. Escape is deliberately out: no released engine has ever sent
      // it for Menu -- the ones that do not send `goBack` send no key at all --
      // and including it would make Back fire on every Escape press in a
      // codebase shared with a desktop target.
      expect(TvKeys.back, <LogicalKeyboardKey>{LogicalKeyboardKey.goBack});
      expect(TvKeys.back, isNot(contains(LogicalKeyboardKey.escape)));
    });

    test('playToggle holds the toggle and not the directional pair', () {
      // The defect this exists to prevent: MPRemoteCommandCenter sends the
      // directional commands, so "Siri, pause" arrives as mediaPause. An app
      // that read it out of a group called playToggle would start playback on
      // being asked to stop.
      expect(TvKeys.playToggle,
          <LogicalKeyboardKey>{LogicalKeyboardKey.mediaPlayPause});
      expect(TvKeys.playToggle, isNot(contains(LogicalKeyboardKey.mediaPlay)));
      expect(TvKeys.playToggle, isNot(contains(LogicalKeyboardKey.mediaPause)));
      expect(TvKeys.transport, contains(LogicalKeyboardKey.mediaPlay));
      expect(TvKeys.transport, contains(LogicalKeyboardKey.mediaPause));
    });

    test('a group cannot be modified by whoever reads it', () {
      expect(() => TvKeys.directional.add(LogicalKeyboardKey.keyA),
          throwsUnsupportedError);
    });
  });
}
