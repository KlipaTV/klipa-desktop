import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/app/desktop_l10n.dart';
import 'package:klipa_player_windows/core/smart_paste.dart';
import 'package:klipa_player_windows/features/library/public_channels_dialog.dart';

void main() {
  group('SmartPaste', () {
    test('extracts Xtream credentials from get.php URL', () {
      const url =
          'http://demo.example.com:8080/get.php?username=alice&password=pw123&type=m3u_plus';
      final creds = SmartPaste.extractXtream(url);
      expect(creds, isNotNull);
      expect(creds!.server, 'http://demo.example.com:8080');
      expect(creds.username, 'alice');
      expect(creds.password, 'pw123');
    });

    test('extracts multilingual structured provider credential blocks', () {
      const blocks = <String>[
        'Servidor: http://demo.example.com:8080\nUsuario: juan\nContraseña: clave123',
        'Serveur: https://demo.example.com\nUtilisateur: marie\nMot de passe: secret',
        'Sunucu: demo.example.com\nPort: 8080\nKullanıcı Adı: ali\nŞifre: pass99',
        'الخادم: http://demo.example.com:8080\nاسم المستخدم: omar\nكلمة المرور: pw42',
      ];
      for (final block in blocks) {
        final creds = SmartPaste.extractXtream(block);
        expect(creds, isNotNull, reason: block);
        expect(creds!.server, contains('demo.example.com'));
        expect(creds.username, isNotEmpty);
        expect(creds.password, isNotEmpty);
      }
    });

    test('extracts direct M3U URL and ignores non-URL text', () {
      expect(
        SmartPaste.extractDirectUrl('List: https://example.com/tv.m3u8.'),
        'https://example.com/tv.m3u8',
      );
      expect(SmartPaste.extractDirectUrl('not a link'), isNull);
    });
  });

  group('DesktopStrings', () {
    test('covers all 11 locales and marks Arabic as RTL', () {
      expect(desktopLocales.length, 11);
      for (final opt in desktopLocales) {
        final s = DesktopStrings(opt.code);
        expect(s.onboardingTitle, isNotEmpty);
        expect(s.publicChannels, isNotEmpty);
        expect(s.isRtl, opt.code == 'ar');
      }
      expect(resolveInitialDesktopLocaleCode('es'), 'es');
      expect(resolveInitialDesktopLocaleCode('xx'), 'en');
    });
  });

  group('parsePublicChannelIndex', () {
    test('parses valid sets and drops malformed entries', () {
      final sets = parsePublicChannelIndex({
        'sets': [
          {
            'code': 'es',
            'name': 'España',
            'regions': ['ES'],
            'channels': 12,
          },
          {
            'code': 'BAD!',
            'name': 'Invalid',
            'regions': ['XX'],
            'channels': 5,
          },
          {
            'code': 'int',
            'name': 'International',
            'regions': <String>[],
            'channels': 8,
          },
        ],
      });
      expect(sets.length, 2);
      expect(sets[0].code, 'es');
      expect(
        sets[0].playlistUri.toString(),
        'https://api.klipa.tv/tools/api/public-channels.m3u?country=es',
      );
      expect(sets[1].code, 'int');
    });
  });
}
