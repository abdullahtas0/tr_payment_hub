import 'package:meta/meta.dart';

/// What the client has to do next for a checkout session.
enum NextActionType {
  /// Open [NextAction.url] (hosted payment page) in a browser or web view.
  redirect,

  /// Nothing; wait for the final status.
  none,
}

/// The next step of a checkout session.
@immutable
final class NextAction {
  /// Creates a next action.
  const NextAction({required this.type, this.url});

  /// Redirect to [url].
  const NextAction.redirect(String this.url) : type = NextActionType.redirect;

  /// No action.
  const NextAction.none() : type = NextActionType.none, url = null;

  /// Creates a next action from [toJson] output.
  factory NextAction.fromJson(Map<String, dynamic> json) => NextAction(
    type: NextActionType.values.byName(json['type'] as String),
    url: json['url'] as String?,
  );

  /// Action type.
  final NextActionType type;

  /// URL for [NextActionType.redirect].
  final String? url;

  /// JSON representation.
  Map<String, dynamic> toJson() => {'type': type.name, 'url': ?url};

  @override
  bool operator ==(Object other) =>
      other is NextAction && other.type == type && other.url == url;

  @override
  int get hashCode => Object.hash(type, url);
}
