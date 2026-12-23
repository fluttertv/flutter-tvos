// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:io';

import '../src/common.dart';

/// The newest section of the changelog becomes the text of the release, so what
/// it says about the SDK and the engine has to be what the release pins. The
/// two are written by hand when a pin moves during a review.
void main() {
  final String changelog = File('CHANGELOG.md').readAsStringSync();
  String pinned(String name) => File('bin/internal/$name').readAsStringSync().trim();

  test('the changelog names the engine that is pinned', () {
    expect(RegExp('engine-[0-9a-f]{40}').firstMatch(changelog)?[0], pinned('engine.version'));
  });

  test('the changelog names the Flutter commit that is pinned', () {
    final RegExpMatch? upgrade = RegExp(
      r'Upgraded to Flutter [0-9.]+\*\* \(`([0-9a-f]{40})`\)',
    ).firstMatch(changelog);
    expect(upgrade?[1], pinned('flutter.version'));
  });
}
