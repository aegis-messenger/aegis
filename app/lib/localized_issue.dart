class LocalizedIssue extends StateError {
  final Map<String, Object?> arguments;
  final Object? cause;
  LocalizedIssue(super.message, {this.arguments = const {}, this.cause});
  @override
  String toString() => message.replaceAllMapped(
    RegExp(r'\{(\w+)\}'),
    (m) => arguments[m[1]].toString(),
  );
}
