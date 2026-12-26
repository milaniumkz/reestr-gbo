import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reestr_ts_demo/data/api_client.dart';

String token(int expiration) =>
    '${base64UrlEncode(utf8.encode('{}'))}.${base64UrlEncode(utf8.encode(jsonEncode({'sub': 'fixture-user', 'sid': 'fixture-session', 'pv': 1, 'exp': expiration})))}.synthetic';
final old = token(1);
final fresh = token(2000000000);
final refreshReply = jsonEncode({'accessToken': fresh, 'refreshToken':'new-fixture-refresh','sessionExpiresAt':'2030-01-01T00:00:00Z'});
const listPath = '/inspections?page=1';
const resolvePath = '/inspections/location/resolve';
void setup() {
  SharedPreferences.setMockInitialValues({'accessToken': old,'refreshToken':'old-fixture-refresh','sessionExpiresAt':'2030-01-01T00:00:00Z'});
}
ApiClient client(MockClient transport) => ApiClient(baseUrl: 'https://example.test/api/v1',httpClient: transport)..setAccessToken(old)..inspectionWorkspace='inspector';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(setup);
  test('expired list read refreshes exactly once and retries exact query, preserves workspace and draft lease', () async {
    final requests = <String>[];
    var invalidated=0;
    final api=client(MockClient((r) async {
      requests.add('${r.method} ${r.url.path}?${r.url.query}');
      if(r.url.path.endsWith('/auth/refresh')) {
        expect(jsonDecode(r.body),{'refreshToken':'old-fixture-refresh'});
        return http.Response(refreshReply,201);
      }
      expect(r.url.query,'page=1');
      expect(r.headers['X-Inspection-Workspace'],'inspector');
      return r.headers['Authorization']=='Bearer $fresh' ? http.Response('{"items":[]}',200) : http.Response('{"message":"Unauthorized"}',401);
    }))..onSessionInvalidated=()=>invalidated++;
    api.draftEditorTokens['fixture-draft']='fixture-lease';
    expect(await api.getJson(listPath),{'items':[]});
    expect(requests,['GET /api/v1/inspections?page=1','POST /api/v1/auth/refresh?','GET /api/v1/inspections?page=1']);
    expect(invalidated,0);
    expect(api.draftEditorTokens['fixture-draft'],'fixture-lease');
    expect((await SharedPreferences.getInstance()).getString('refreshToken'),'new-fixture-refresh');
  });
  test('geolocation POST prior auth rejection retries unchanged body with new token only once',() async {
    final body={'lat':51.1,'lng':71.4}; var refresh=0; final sent=<Map<String,dynamic>>[];
    final api=client(MockClient((r) async {
      if(r.url.path.endsWith('/auth/refresh')) {refresh++;return http.Response(refreshReply,201);}
      expect(r.url.path,'/api/v1/inspections/location/resolve'); expect(r.method,'POST');
      sent.add(Map<String,dynamic>.from(jsonDecode(r.body)));
      return r.headers['Authorization']=='Bearer $fresh'?http.Response('{"address":"fixture"}',201):http.Response('{}',401);
    }));
    expect(await api.postJson(resolvePath,body),{'address':'fixture'});
    expect(sent,[body,body]);expect(refresh,1);
  });
  test('three concurrent protected reads share one refresh and each completes',() async {
    int refresh=0; int oldRequests=0;
    final release=Completer<void>();
    final api=client(MockClient((r) async {
      if(r.url.path.endsWith('/auth/refresh')) {
        refresh++; await release.future; return http.Response(refreshReply,201);
      }
      if(r.headers['Authorization']=='Bearer $old'){oldRequests++; if(oldRequests==3&&!release.isCompleted) release.complete();return http.Response('{}',401);}
      return http.Response('{"ok":true}',200);
    }));
    final result=await Future.wait(List.generate(3,(_) => api.getJson(listPath))).timeout(const Duration(seconds:10));
    expect(result,[{'ok':true},{'ok':true},{'ok':true}]);expect(refresh,1);
  });
  test('genuine refresh 401 invalidates only current session and does not retry operation',() async {
    var invalidated=0;var protectedCalls=0;
    final api=client(MockClient((r) async {
      if(!r.url.path.endsWith('/auth/refresh')) protectedCalls++;
      return http.Response('{}',401);
    }))..onSessionInvalidated=()=>invalidated++;
    await expectLater(api.getJson(listPath),throwsA(isA<ApiException>()));
    expect(protectedCalls,1);expect(invalidated,1);
    expect((await SharedPreferences.getInstance()).getString('accessToken'),isNull);
  });
  test('transient refresh failure leaves login credentials intact',() async {
    var invalidated=0;
    final api=client(MockClient((r) async {
      return http.Response('{}',r.url.path.endsWith('/auth/refresh')?503:401);
    }))..onSessionInvalidated=()=>invalidated++;
    await expectLater(api.getJson(listPath),throwsA(isA<ApiException>()));
    expect(invalidated,0);
    expect((await SharedPreferences.getInstance()).getString('refreshToken'),'old-fixture-refresh');
  });
  test('forbidden access does not silently refresh or bypass permission',() async {
    var called=0;var invalidated=0;
    final api=client(MockClient((r) async {called++;expect(r.url.path,'/api/v1/inspections');return http.Response('{}',403);}))..onSessionInvalidated=()=>invalidated++;
    await expectLater(api.getJson(listPath),throwsA(isA<ApiException>()));
    expect(called,1);expect(invalidated,0);
  });
}
