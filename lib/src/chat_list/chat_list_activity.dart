import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';

/// What a [ChatListActivity] drives: the offset of the list, the bounds it can
/// reach and the hand-over to the next activity.
///
/// Modelled on Flutter's `ScrollActivityDelegate`; the list state is the
/// implementation.
abstract class ChatListActivityDelegate {
  /// Ticker provider the activities run their animations against.
  TickerProvider get vsync;

  /// Offset the content is currently scrolled by.
  double get pixels;

  /// Largest offset the content can be scrolled to.
  double get maxScrollExtent;

  /// Moves the content to [value], without touching the pin to the end.
  void setPixels(double value);

  /// Moves the content by [delta] pixels, as a drag or a wheel does.
  void applyUserOffset(double delta);

  /// Glues the newest item to the bottom edge.
  void pinToEnd();

  /// Ends the current activity and leaves the list idle.
  void goIdle();

  /// Starts a ballistic activity that settles the list from [velocity].
  void goBallistic(double velocity);
}

/// Base class for what the list is doing with its offset on its own behalf:
/// sitting still, coasting after a fling or sliding to a message.
///
/// Modelled on Flutter's `ScrollActivity`: the list runs exactly one activity,
/// starting another disposes the one that was running, and the activity reaches
/// the list only through [ChatListActivityDelegate].
abstract class ChatListActivity {
  ChatListActivity(this.delegate);

  final ChatListActivityDelegate delegate;

  bool _disposed = false;

  /// Whether [dispose] already ran.
  @protected
  bool get isDisposed => _disposed;

  /// Stops the activity. Called when another activity takes over.
  @mustCallSuper
  void dispose() {
    _disposed = true;
  }
}

/// The list is not moving on its own: only the reader moves it.
class IdleChatListActivity extends ChatListActivity {
  IdleChatListActivity(super.delegate);
}

/// Coasts the list after a fling until the simulation settles.
class BallisticChatListActivity extends ChatListActivity {
  BallisticChatListActivity(super.delegate, Simulation simulation) {
    _position = simulation.x(0);
    _controller =
        AnimationController.unbounded(
            debugLabel: 'BallisticChatListActivity',
            vsync: delegate.vsync,
          )
          ..addListener(_tick)
          ..animateWith(simulation).whenComplete(_end);
  }

  late final AnimationController _controller;
  late double _position;

  void _tick() {
    final next = _controller.value;
    final delta = next - _position;
    _position = next;
    if (delta == 0) return;
    // Measuring the band can re-derive the offset to keep the content where the
    // reader sees it, so the step is applied to the offset the list has now
    // instead of jumping to the absolute position the simulation started from.
    delegate.applyUserOffset(delta);
    if (delegate.pixels >= delegate.maxScrollExtent - 0.5) {
      delegate.pinToEnd();
    }
    // Clamping at either edge already stopped the visible motion; end the
    // activity so it does not keep ticking or resume after history prepends.
    if (delegate.pixels <= 0.0 ||
        delegate.pixels >= delegate.maxScrollExtent - 0.5) {
      delegate.goIdle();
    }
  }

  void _end() {
    if (isDisposed) return;
    delegate.goIdle();
  }

  @override
  void dispose() {
    super.dispose();
    _controller.dispose();
  }
}

/// Returns the spring simulation that carries a jump slide from [from] to
/// [to].
///
/// The spring is critically damped, so the slide approaches the target without
/// overshooting it, and [ScrollSpringSimulation] snaps to [to] when done. The
/// duration follows the distance the slide has to cover.
Simulation chatListJumpSimulation(double from, double to) {
  return ScrollSpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 300, ratio: 1),
    from,
    to,
    0,
    tolerance: const Tolerance(distance: 0.5, velocity: 2),
  );
}

/// Drives the list offset with a [Simulation] until it settles.
class DrivenChatListActivity extends ChatListActivity {
  DrivenChatListActivity(
    super.delegate,
    Simulation simulation, {
    this.onSettled,
  }) {
    _controller =
        AnimationController.unbounded(
            value: simulation.x(0),
            debugLabel: 'DrivenChatListActivity',
            vsync: delegate.vsync,
          )
          ..addListener(_tick)
          ..animateWith(simulation).whenComplete(_end);
  }

  /// Runs once the simulation settled on its target.
  final VoidCallback? onSettled;

  late final AnimationController _controller;

  void _tick() => delegate.setPixels(_controller.value);

  void _end() {
    if (isDisposed) return;
    delegate.goIdle();
    onSettled?.call();
  }

  @override
  void dispose() {
    super.dispose();
    _controller.dispose();
  }
}
