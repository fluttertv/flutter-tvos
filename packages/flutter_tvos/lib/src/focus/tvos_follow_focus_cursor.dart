// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/widgets.dart'
    show
        BuildContext,
        ErrorDescription,
        FlutterError,
        FlutterErrorDetails,
        Focus,
        FocusNode,
        FocusScopeNode,
        MergeSemantics,
        Semantics,
        State,
        StatefulWidget,
        Widget;

import '../platform_extension.dart' show FlutterTvosPlatform;

/// Moves Flutter's focus to a focusable you cannot edit, when the tvOS focus
/// cursor lands on it.
///
/// **Reach for this only for a widget whose source you do not own.** A widget
/// you write needs no wrapper: put `onFocus` on the [Semantics] it already has,
/// beside its tap, and the handler is already on the node the focus engine
/// names.
///
/// ```dart
/// Semantics(
///   container: true,
///   button: true,
///   label: title,
///   onFocus: () => _node.requestFocus(),
///   child: InkWell(focusNode: _node, onTap: open, child: artwork),
/// )
/// ```
///
/// That costs one parameter, keeps the subtree's inner semantics nodes, and
/// adds no focus node. This widget exists for the case that recipe cannot
/// reach: a Material button, a player control, a third-party widget.
///
/// ## Why any of this is needed
///
/// Under VoiceOver or Switch Control on tvOS the cursor rides the platform's
/// focus engine, not the accessibility-focus callback a phone uses. The engine
/// moves native focus to the object being read and Flutter's own focus does not
/// follow, so Select -- which arrives as a key -- activates the widget Flutter
/// focused rather than the one the viewer heard. Measured with VoiceOver on an
/// Apple TV 4K running tvOS 27.2.1; Switch Control sets the same flag the engine
/// gates on and is expected to behave the same way, which has not been measured.
///
/// The engine answers by dispatching [SemanticsAction.focus] to the node that
/// took native focus. The framework routes that action to whatever handler
/// `SemanticsProperties.onFocus` registered on that node -- and the [Focus]
/// widget registers one on every platform except `TargetPlatform.iOS`, which is
/// what tvOS reports itself as. So on this platform the only handlers that exist
/// are the ones a widget registers by hand. When that exclusion is lifted
/// upstream -- flutter/flutter#150030 is the blocker its TODO names -- a plain
/// [Focus] will do and neither this widget nor the recipe above will be needed.
///
/// ## Wrap a leaf
///
/// Wrap one focusable widget with nothing focusable inside it. The handler can
/// only reach the child's semantics node by merging the subtree into it, and a
/// merge leaves one node with one tap where there were two:
///
///  * a second control drawn on the same tile -- a "Record" button, a "More
///    info" -- stops being reachable with a screen reader on, while staying
///    reachable with the arrow keys off. That is a control sighted viewers have
///    and blind viewers do not.
///  * the merged node answers with whichever child's tap absorbed last, so a
///    tile with a nested button can be announced as the tile and activated as
///    the button.
///  * a subtree containing a text field carries that field's flag onto the
///    merged node, and the engine never sends the focus action to a text field,
///    so focus stops following for the whole card.
///
/// None of that applies to the recipe above, which is the other reason to
/// prefer it.
///
/// ## What it does not do
///
/// It covers one direction: the cursor moves Flutter's focus. The other one is
/// the engine's own. When Flutter's focus moves, the engine that dispatches the
/// focus action also takes the cursor along, from a widget of this app that the
/// cursor is on, so nothing has to be wrapped for it.
///
/// It does not scroll. While an assistive technology runs the platform does, for
/// a swipe on its own and after an arrow key together with Flutter, and the
/// focused tile can be left partly cut off. The README says what to do about
/// that. Give each item a stable key, so that a rebuild does not destroy the
/// node the cursor is on.
///
/// On any platform other than tvOS, an iPhone or iPad included, this is a
/// passthrough that builds [child] alone. Nothing asks for focus through this
/// action on a phone, every other platform's [Focus] registers the handler
/// itself, and merging the subtree would cost a shared build an accessibility
/// regression for no gain.
class TvOSFollowFocusCursor extends StatefulWidget {
  /// Creates a wrapper that lets the tvOS focus cursor move Flutter's focus.
  const TvOSFollowFocusCursor({super.key, this.focusNode, required this.child});

  /// The node to focus when the platform asks.
  ///
  /// It must be a node [child] itself uses and that is currently in the tree.
  /// When null, the outermost focusable node inside [child] is focused instead.
  final FocusNode? focusNode;

  /// The focusable widget whose focus should follow the cursor.
  final Widget child;

  @override
  State<TvOSFollowFocusCursor> createState() => _TvOSFollowFocusCursorState();
}

class _TvOSFollowFocusCursorState extends State<TvOSFollowFocusCursor> {
  /// Never focusable and never in traversal order: it holds a place in the focus
  /// tree so the child's own nodes can be found from here, and nothing else.
  /// `includeSemantics: false` for the same reason -- these are the three
  /// arguments `FocusTraversalGroup` passes for the same job.
  late final FocusNode _probe = FocusNode(
    debugLabel: 'TvOSFollowFocusCursor',
    skipTraversal: true,
    canRequestFocus: false,
  );

  bool _reported = false;
  bool _explained = false;

  @override
  void dispose() {
    _probe.dispose();
    super.dispose();
  }

  /// Reported rather than asserted: the only way to reach any of these is with
  /// an assistive technology running, which is a licensee's QA rather than a
  /// developer's debug build, and a release console is where it will be seen.
  /// Latched, because a cursor sweeping a rail would otherwise report per tile.
  void _reportUnhonoured(String what) {
    if (_reported) {
      return;
    }
    _reported = true;
    FlutterError.reportError(
      FlutterErrorDetails(
        exception:
            StateError('TvOSFollowFocusCursor could not move focus: $what'),
        library: 'flutter_tvos',
        context: ErrorDescription(
          'while the tvOS focus engine asked for focus under an assistive '
          "technology. Flutter's focus did not move, so Select will activate "
          'whatever else is focused -- the defect this widget exists to remove.',
        ),
      ),
    );
  }

  /// Says once, in a debug build, why [node] did not take focus.
  ///
  /// Something in the app keeps focus out, which is a decision and no defect, so
  /// it is not reported. But the control is still in the semantics tree. The
  /// cursor lands on it and Select activates something else, which looks as if
  /// this widget did not work.
  ///
  /// Not said when a scope is what keeps focus out: a route's scope does so
  /// while the route is on its way out, and is gone a moment later.
  void _explainRefusal(FocusNode node) {
    assert(() {
      final List<FocusNode> keepingOut = node.ancestors
          .where((FocusNode ancestor) => !ancestor.descendantsAreFocusable)
          .toList();
      if (_explained || keepingOut.any((FocusNode it) => it is FocusScopeNode)) {
        return true;
      }
      _explained = true;
      final String why = keepingOut.isEmpty
          ? 'its focus node (${node.debugLabel ?? 'unnamed'}) has canRequestFocus '
              'set to false'
          : 'an ancestor such as ExcludeFocus keeps focus out';
      debugPrint(
        'TvOSFollowFocusCursor: the tvOS cursor is on a control that takes no '
        "focus: $why. Flutter's focus stays where it was, and Select activates "
        'what has it. If the control is meant to be out of reach, wrap it in '
        'ExcludeSemantics as well, so that the cursor does not land on it.',
      );
      return true;
    }());
  }

  void _takeFocus() {
    if (!mounted) {
      return;
    }
    final FocusNode? explicit = widget.focusNode;
    if (explicit != null) {
      // `parent`, and not only `canRequestFocus`: a detached node answers true
      // because it has no ancestors to refuse, and -requestFocus on one defers
      // the request until something attaches it, stealing focus from the viewer
      // later with nothing on screen to explain it.
      if (explicit.parent == null) {
        _reportUnhonoured('the focusNode given to it is in no widget tree');
      } else if (explicit.canRequestFocus) {
        explicit.requestFocus();
      } else {
        // Kept out on purpose -- a modal is up -- and moving focus into it would
        // be worse than the mismatch.
        _explainRefusal(explicit);
      }
      return;
    }
    // Outermost first, by walking children a level at a time. `descendants` is
    // post-order, so its first focusable is the *deepest* one: for a tile whose
    // row ends in an icon button that picks the icon, while the merge has put
    // the tile's announcement on the same node -- the viewer hears the tile and
    // Select presses the icon, which is this widget's own defect reinstated. The
    // announcement describes the outer control, so the outer control is the one
    // that must take focus.
    FocusNode? refusing;
    List<FocusNode> level = _probe.children.toList();
    while (level.isNotEmpty) {
      final List<FocusNode> next = <FocusNode>[];
      for (final FocusNode node in level) {
        // A node outside the traversal order holds a place for something else,
        // as [_probe] does. A FocusTraversalGroup around a GestureDetector does
        // not make that focusable.
        if (!node.skipTraversal) {
          if (node.canRequestFocus) {
            node.requestFocus();
            return;
          }
          refusing ??= node;
        }
        next.addAll(node.children);
      }
      level = next;
    }
    // The child has a node, and the node says no. That is not the same as having
    // none, and must not use up the one report made about that.
    if (refusing != null) {
      _explainRefusal(refusing);
      return;
    }
    _reportUnhonoured('the wrapped child has no focusable descendant, so there '
        'is no node to focus -- a GestureDetector or a bare tappable owns none');
  }

  /// Asks the operating system rather than `defaultTargetPlatform`, which is iOS
  /// on an iPhone and an iPad as well. The web comes first because there is no
  /// operating system to ask there, and asking throws.
  bool get _onTvos => !kIsWeb && FlutterTvosPlatform.isTvos;

  @override
  Widget build(BuildContext context) {
    if (!_onTvos) {
      return widget.child;
    }
    // [MergeSemantics] is load-bearing, not decoration. The focus engine only
    // considers nodes carrying a tap and the engine dispatches the action to
    // that node's id, so the handler has to be on the child's own node. An
    // annotation above it, with `container` either way, lands on an ancestor
    // node the engine never names -- measured, of five placements only the two
    // wrapped in [MergeSemantics] put the action where it is read.
    return Focus(
      focusNode: _probe,
      includeSemantics: false,
      child: MergeSemantics(
        child: Semantics(
          onFocus: _takeFocus,
          child: widget.child,
        ),
      ),
    );
  }
}
