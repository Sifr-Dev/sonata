import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/cast/dlna_client.dart';
import 'package:sonata/data/cast/multicast_lock.dart';

void main() {
  group('discovery multicast lock helper', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('sonata/multicast');
    final calls = <String>[];

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      calls.clear();
    });

    test('acquire reports held and release completes', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return call.method == 'acquire' ? true : null;
          });
      expect(await acquireDiscoveryMulticastLock(), isTrue);
      await releaseDiscoveryMulticastLock();
      expect(calls, ['acquire', 'release']);
    });

    test('acquire returning false propagates', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => false);
      expect(await acquireDiscoveryMulticastLock(), isFalse);
    });

    test('missing native side degrades to no-lock, never throws', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw MissingPluginException('no native side');
          });
      expect(await acquireDiscoveryMulticastLock(), isFalse);
      await releaseDiscoveryMulticastLock(); // must not throw
    });

    test('no handler registered at all is also tolerated', () async {
      expect(await acquireDiscoveryMulticastLock(), isFalse);
      await releaseDiscoveryMulticastLock();
    });
  });

  group('ssdpAdvertisement', () {
    SsdpResponse parse(String raw) => parseSsdpResponse(raw);

    const renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';

    test('M-SEARCH response with renderer ST accepted (targeted)', () {
      final ad = ssdpAdvertisement(
        parse(
          'HTTP/1.1 200 OK\r\n'
          'LOCATION: http://192.168.1.50:8200/desc.xml\r\n'
          'ST: $renderer\r\n'
          '\r\n',
        ),
        acceptAnySt: false,
      );
      expect(ad.goodbye, isFalse);
      expect(ad.location.toString(), 'http://192.168.1.50:8200/desc.xml');
    });

    test('NOTIFY ssdp:alive with renderer NT accepted (targeted)', () {
      final ad = ssdpAdvertisement(
        parse(
          'NOTIFY * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'NT: $renderer\r\n'
          'NTS: ssdp:alive\r\n'
          'LOCATION: http://192.168.1.51:8200/desc.xml\r\n'
          '\r\n',
        ),
        acceptAnySt: false,
      );
      expect(ad.goodbye, isFalse);
      expect(ad.location.toString(), 'http://192.168.1.51:8200/desc.xml');
    });

    test('NOTIFY ssdp:byebye withdraws the location', () {
      final ad = ssdpAdvertisement(
        parse(
          'NOTIFY * HTTP/1.1\r\n'
          'NT: $renderer\r\n'
          'NTS: ssdp:byebye\r\n'
          'LOCATION: http://192.168.1.51:8200/desc.xml\r\n'
          '\r\n',
        ),
        acceptAnySt: false,
      );
      expect(ad.goodbye, isTrue);
      expect(ad.location.toString(), 'http://192.168.1.51:8200/desc.xml');
    });

    test('non-renderer ST rejected targeted, accepted ssdp:all', () {
      final parsed = parse(
        'HTTP/1.1 200 OK\r\n'
        'LOCATION: http://192.168.1.52:8200/desc.xml\r\n'
        'ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n'
        '\r\n',
      );
      expect(ssdpAdvertisement(parsed, acceptAnySt: false).location, isNull);
      expect(
        ssdpAdvertisement(parsed, acceptAnySt: true).location.toString(),
        'http://192.168.1.52:8200/desc.xml',
      );
    });

    test('missing LOCATION yields nothing', () {
      final ad = ssdpAdvertisement(
        parse('HTTP/1.1 200 OK\r\nST: $renderer\r\n\r\n'),
        acceptAnySt: true,
      );
      expect(ad.location, isNull);
      expect(ad.goodbye, isFalse);
    });
  });
}
