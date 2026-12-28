import 'dart:convert';
import 'contract.g.dart';

typedef Wire = Map<String, dynamic>;

/// Interpreter for the JSON Schema subset used in the frozen contract.
bool matchesSchema(dynamic rule, dynamic value) {
  if (rule is bool) return rule;
  if (rule is! Map) return false;
  bool matches(dynamic r) => matchesSchema(r, value);
  if (rule.containsKey(r'$ref')) {
    return matches(stellarSchemas[rule[r'$ref'].split('/').last]);
  }
  if (rule.containsKey('const') && value != rule['const']) return false;
  if (rule['enum'] != null && !rule['enum'].contains(value)) return false;
  if (rule['allOf'] != null && !(rule['allOf'] as List).every(matches)) {
    return false;
  }
  if (rule['anyOf'] != null && !(rule['anyOf'] as List).any(matches)) {
    return false;
  }
  if (rule['oneOf'] != null &&
      (rule['oneOf'] as List).where(matches).length != 1) {
    return false;
  }
  if (rule['if'] != null &&
      !matches(rule[matches(rule['if']) ? 'then' : 'else'] ?? true)) {
    return false;
  }
  final type = rule['type'];
  final actual = switch (value) {
    null => 'null',
    String() => 'string',
    int() => 'integer',
    bool() => 'boolean',
    List() => 'array',
    Map() => 'object',
    _ => 'invalid',
  };
  if (type != null &&
      !(type is List ? type.contains(actual) : type == actual)) {
    return false;
  }
  if (value is Map) {
    for (final key in rule['required'] ?? const []) {
      if (!value.containsKey(key)) return false;
    }
    final props = rule['properties'] ?? const {};
    for (final key in value.keys) {
      if (!matchesSchema(
        props[key] ?? rule['additionalProperties'] ?? true,
        value[key],
      )) {
        return false;
      }
    }
  }
  if (value is List) {
    if (value.length < (rule['minItems'] ?? 0) ||
        value.length > (rule['maxItems'] ?? value.length)) {
      return false;
    }
    if (rule['uniqueItems'] == true && value.toSet().length != value.length) {
      return false;
    }
    if (rule['items'] != null &&
        !value.every((v) => matchesSchema(rule['items'], v))) {
      return false;
    }
    if (rule['contains'] != null) {
      final n = value.where((v) => matchesSchema(rule['contains'], v)).length;
      if (n < (rule['minContains'] ?? 1) || n > (rule['maxContains'] ?? n)) {
        return false;
      }
    }
  }
  if (value is int &&
      (value < (rule['minimum'] ?? value) ||
          value > (rule['maximum'] ?? value))) {
    return false;
  }
  if (value is String) {
    if (value.length < (rule['minLength'] ?? 0) ||
        value.length > (rule['maxLength'] ?? value.length)) {
      return false;
    }
    if (rule['pattern'] != null && !RegExp(rule['pattern']).hasMatch(value)) {
      return false;
    }
    if (rule['format'] == 'date-time' &&
        DateTime.tryParse(value)?.isUtc != true) {
      return false;
    }
    if (rule['format'] == 'uuid' &&
        !RegExp(
          r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
        ).hasMatch(value)) {
      return false;
    }
    if (rule['contentEncoding'] == 'base64') {
      try {
        if (base64Encode(base64Decode(value)) != value) return false;
      } on FormatException {
        return false;
      }
    }
  }
  return true;
}
