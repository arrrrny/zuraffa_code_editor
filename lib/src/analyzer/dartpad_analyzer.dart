import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../code/code.dart';
import 'abstract.dart';
import 'models/analysis_result.dart';
import 'models/issue.dart';
import 'models/issue_type.dart';

// Example for implementation of Analyzer for Dart.
class DartPadAnalyzer extends AbstractAnalyzer {
  DartPadAnalyzer({
    http.Client? client,
    Uri? endpoint,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? _sharedClient,
       _endpoint = endpoint ?? Uri.parse(_url);

  static const _url =
      'https://stable.api.dartpad.dev/api/dartservices/v2/analyze';

  /// One client for every analyzer in the process.
  ///
  /// An [http.Client] owns a connection pool, so a fresh client per call (the
  /// old behavior) leaked one pool per analyze. The client lives for the
  /// process; a caller that wants a different one injects it.
  static final http.Client _sharedClient = http.Client();

  final http.Client _client;
  final Uri _endpoint;

  /// Upper bound on one analyze request, so a stalled DartPad service cannot
  /// leave the editor's debounced analysis pending forever.
  final Duration timeout;

  @override
  Future<AnalysisResult> analyze(Code code) async {
    final response = await _client
        .post(
          _endpoint,
          body: json.encode({'source': code.text}),
          encoding: utf8,
        )
        .timeout(timeout);

    if (response.statusCode != 200) {
      throw http.ClientException(
        'DartPad analyzer responded with HTTP ${response.statusCode}',
        _endpoint,
      );
    }

    final decodedResponse = jsonDecode(utf8.decode(response.bodyBytes));
    final issueMaps = decodedResponse is Map<String, Object?>
        ? decodedResponse['issues']
        : null;

    if (issueMaps is! Iterable || (issueMaps.isEmpty)) {
      return const AnalysisResult(issues: []);
    }

    final issues = issueMaps
        .cast<Map<String, Object?>>()
        .map(issueFromJson)
        .toList(growable: false);
    return AnalysisResult(issues: issues);
  }
}

// Converts json to Issue object for the DartAnalyzer.
Issue issueFromJson(Map<String, Object?> json) {
  final type = mapIssueType(json['kind'] as String?);
  return Issue(
    line: (json['line'] as int? ?? 1) - 1,
    message: json['message'] as String? ?? '',
    suggestion: json['correction'] as String?,
    type: type,
    url: json['url'] as String?,
  );
}

IssueType mapIssueType(String? type) {
  switch (type) {
    case 'error':
      return IssueType.error;
    case 'warning':
      return IssueType.warning;
    case 'info':
      return IssueType.info;
    default:
      return IssueType.warning;
  }
}
