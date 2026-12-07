/// Payment state machine.
library;

import '../enums.dart';

/// Allowed [PaymentStatus] transitions.
///
/// Terminal states (`failed`, `refunded`, `canceled`) have no outgoing
/// transitions. `unknown` can only be resolved by a status query.
const Map<PaymentStatus, Set<PaymentStatus>> paymentStatusTransitions = {
  PaymentStatus.created: {
    PaymentStatus.requiresAction,
    PaymentStatus.processing,
    PaymentStatus.succeeded,
    PaymentStatus.failed,
    PaymentStatus.unknown,
    PaymentStatus.canceled,
  },
  PaymentStatus.requiresAction: {
    PaymentStatus.processing,
    PaymentStatus.succeeded,
    PaymentStatus.failed,
    PaymentStatus.unknown,
    PaymentStatus.canceled,
  },
  PaymentStatus.processing: {
    PaymentStatus.succeeded,
    PaymentStatus.failed,
    PaymentStatus.unknown,
    PaymentStatus.canceled,
  },
  PaymentStatus.unknown: {
    PaymentStatus.requiresAction,
    PaymentStatus.processing,
    PaymentStatus.succeeded,
    PaymentStatus.failed,
    PaymentStatus.canceled,
  },
  PaymentStatus.succeeded: {
    PaymentStatus.partiallyRefunded,
    PaymentStatus.refunded,
    PaymentStatus.canceled,
  },
  PaymentStatus.partiallyRefunded: {
    PaymentStatus.partiallyRefunded,
    PaymentStatus.refunded,
  },
  PaymentStatus.failed: {},
  PaymentStatus.refunded: {},
  PaymentStatus.canceled: {},
};

/// Transition helpers for [PaymentStatus].
extension PaymentStatusTransitions on PaymentStatus {
  /// Whether no further transition is possible.
  bool get isTerminal => paymentStatusTransitions[this]!.isEmpty;

  /// Whether money was captured at some point (`succeeded` or later).
  bool get isPaid =>
      this == PaymentStatus.succeeded ||
      this == PaymentStatus.partiallyRefunded ||
      this == PaymentStatus.refunded;

  /// Whether moving to [next] is allowed.
  bool canTransitionTo(PaymentStatus next) =>
      paymentStatusTransitions[this]!.contains(next);

  /// Returns [next] if the transition is allowed, otherwise throws a
  /// [StateError].
  PaymentStatus transitionTo(PaymentStatus next) {
    if (!canTransitionTo(next)) {
      throw StateError('Invalid payment transition: $name -> ${next.name}');
    }
    return next;
  }
}
