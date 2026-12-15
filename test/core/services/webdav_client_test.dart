import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/webdav_client.dart';
import 'package:qingka/core/services/webdav_config.dart';

class _RecordedRequest {
  _RecordedRequest(this.options, this.body);

  final RequestOptions options;
  final String body;
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final requests = <_RecordedRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    var body = '';
    if (requestStream != null) {
      final chunks = <int>[];
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
      body = utf8.decode(chunks);
    }
    requests.add(_RecordedRequest(options, body));
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _body(
  int status,
  String content, {
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    content,
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
      ...?headers,
    },
  );
}

Dio _dio(_FakeAdapter adapter) =>
    Dio(BaseOptions(validateStatus: (_) => true, followRedirects: true))
      ..httpClientAdapter = adapter;

const _config = WebDavConfig(
  baseUrl: 'https://dav.example.com/remote.php/dav/files/me/',
  username: 'alice',
  password: 'secret',
  remotePath: 'qingka/sync',
);

void main() {
  test('normalizes base URL and remote path', () {
    expect(
      normalizeWebDavBaseUrl(' https://dav.example.com/dav/ '),
      'https://dav.example.com/dav',
    );
    expect(normalizeWebDavRemotePath('/qingka/sync/'), 'qingka/sync');
    expect(normalizeWebDavRemotePath(''), '');
    expect(isSupportedWebDavUrl('https://dav.example.com'), isTrue);
    expect(isSupportedWebDavUrl('http://192.168.1.2:8080'), isTrue);
    expect(isSupportedWebDavUrl('ftp://dav.example.com'), isFalse);
    expect(isSupportedWebDavUrl('dav.example.com'), isFalse);
  });

  test('builds encoded file and directory URIs', () {
    final client = WebDavClient(dio: _dio(_FakeAdapter((_) => _body(200, ''))));
    expect(
      client.fileUri(_config).toString(),
      'https://dav.example.com/remote.php/dav/files/me/qingka/sync/qingka-sync.json',
    );
    expect(
      client.directoryUri(_config).toString(),
      'https://dav.example.com/remote.php/dav/files/me/qingka/sync/',
    );
    final spaced = _config.copyWith(remotePath: '我的 同步/轻卡');
    expect(
      client.fileUri(spaced).toString(),
      'https://dav.example.com/remote.php/dav/files/me/%E6%88%91%E7%9A%84%20%E5%90%8C%E6%AD%A5/%E8%BD%BB%E5%8D%A1/qingka-sync.json',
    );
  });

  test(
    'download returns null on 404 and parses content + etag on 200',
    () async {
      final adapter = _FakeAdapter((_) => _body(404, ''));
      final client = WebDavClient(dio: _dio(adapter));
      expect(await client.download(_config), isNull);

      final adapter2 = _FakeAdapter(
        (_) => _body(
          200,
          '{"app":"qingka"}',
          headers: {
            'etag': ['"abc"'],
          },
        ),
      );
      final client2 = WebDavClient(dio: _dio(adapter2));
      final file = await client2.download(_config);
      expect(file!.content, '{"app":"qingka"}');
      expect(file.etag, '"abc"');
      final request = adapter2.requests.single;
      expect(request.options.method, 'GET');
      expect(
        request.options.headers['Authorization'],
        'Basic ${base64Encode(utf8.encode('alice:secret'))}',
      );
    },
  );

  test('download maps auth failure to a readable message', () async {
    final client = WebDavClient(dio: _dio(_FakeAdapter((_) => _body(401, ''))));
    await expectLater(
      client.download(_config),
      throwsA(
        isA<WebDavException>().having(
          (e) => e.message,
          'message',
          contains('认证失败'),
        ),
      ),
    );
  });

  test('ensureDirectory creates each path segment and tolerates 405', () async {
    var index = 0;
    final adapter = _FakeAdapter((_) {
      // First segment created, second already exists.
      return _body(index++ == 0 ? 201 : 405, '');
    });
    final client = WebDavClient(dio: _dio(adapter));
    await client.ensureDirectory(_config);

    expect(adapter.requests.map((r) => r.options.method), ['MKCOL', 'MKCOL']);
    expect(adapter.requests.map((r) => r.options.uri.toString()), [
      'https://dav.example.com/remote.php/dav/files/me/qingka/',
      'https://dav.example.com/remote.php/dav/files/me/qingka/sync/',
    ]);
  });

  test('upload sends If-Match and throws conflict on 412', () async {
    final adapter = _FakeAdapter((options) {
      if (options.method == 'MKCOL') return _body(405, '');
      return _body(412, '');
    });
    final client = WebDavClient(dio: _dio(adapter));
    await expectLater(
      client.upload(_config, '{}', etag: '"v1"'),
      throwsA(isA<WebDavConflictException>()),
    );
    final put = adapter.requests.last;
    expect(put.options.method, 'PUT');
    expect(put.options.headers['If-Match'], '"v1"');
    expect(put.body, '{}');
  });

  test('upload succeeds and returns the new etag', () async {
    final adapter = _FakeAdapter((options) {
      if (options.method == 'MKCOL') return _body(405, '');
      return _body(
        201,
        '',
        headers: {
          'etag': ['"v2"'],
        },
      );
    });
    final client = WebDavClient(dio: _dio(adapter));
    final etag = await client.upload(_config, '{"ok":true}');
    expect(etag, '"v2"');
    final put = adapter.requests.last;
    expect(put.options.headers['If-Match'], isNull);
    expect(put.body, '{"ok":true}');
  });

  test('testConnection probes write access then deletes the probe', () async {
    final adapter = _FakeAdapter((options) {
      if (options.method == 'MKCOL') return _body(405, '');
      if (options.method == 'PUT') return _body(201, '');
      if (options.method == 'DELETE') return _body(204, '');
      return _body(500, '');
    });
    final client = WebDavClient(dio: _dio(adapter));
    await client.testConnection(_config);
    expect(
      adapter.requests.map((r) => r.options.method),
      containsAllInOrder(['MKCOL', 'MKCOL', 'PUT', 'DELETE']),
    );
  });

  test('network errors are wrapped in WebDavException', () async {
    final adapter = _FakeAdapter(
      (_) => throw DioException.connectionError(
        requestOptions: RequestOptions(path: '/'),
        reason: 'offline',
      ),
    );
    final client = WebDavClient(dio: _dio(adapter));
    await expectLater(
      client.download(_config),
      throwsA(
        isA<WebDavException>().having(
          (e) => e.message,
          'message',
          contains('无法连接服务器'),
        ),
      ),
    );
  });
}
