import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Service artwork with Karryam colour accents and recognisable vehicle silhouettes.
/// Decorative only: the enclosing service card supplies the accessible label.
class HomeServiceArt extends StatelessWidget {
  const HomeServiceArt(this.kind, {super.key, this.width = 116});
  final String kind;
  final double width;
  @override
  Widget build(BuildContext context) {
    if (kind == 'car' || kind == 'truck') {
      return Image.asset(
        'assets/services/home-$kind-illustration.png',
        width: width,
        height: width * .77,
        fit: BoxFit.contain,
        cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).ceil(),
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      );
    }
    final shape = switch (kind) {
      'parcel' =>
        '''
        <path d="m5 65 19-8 17 10-10 15L5 77Z" fill="#166AA9"/>
        <path d="m20 59 10-7q5-3 10 0l16 11-6 13-10-1-12-8Z" fill="#B87852"/>
        <path d="m38 29 36-13 31 18-36 15Z" fill="#EAD0A5"/>
        <path d="m38 29 31 20v35L38 66Z" fill="url(#kraft)"/>
        <path d="m69 49 36-15v36L69 84Z" fill="#C69B64"/>
        <path d="m51 24 31 19v16l10-4V39L63 20Z" fill="#02BFAE"/>
        <path d="m76 62 19-8v12l-19 8Z" fill="#FFF7E8"/>
        <path d="m79 61 12-5m-12 8 9-4" stroke="#9F805A" stroke-width="1.5"/>
        <path d="m106 65 12-6 17 8v17l-22 5-18-6-15-8q-5-5 0-8 2-2 6 0l10 5Z" fill="#D99B72"/>
        <path d="m118 59 18 4v23l-18 3Z" fill="#00AFA5"/>
        <path d="m89 76 12 4" stroke="#B87852" stroke-width="2" stroke-linecap="round"/>
      ''',
      'food' =>
        '''
        <ellipse cx="68" cy="81" rx="49" ry="10" fill="#C9DDE6"/>
        <path d="M23 42h89c-3 30-18 41-45 41S26 68 23 42" fill="url(#bowl)"/>
        <path d="M29 58q39 19 77-1" fill="none" stroke="#52CFC1" stroke-width="2"/>
        <ellipse cx="67" cy="42" rx="45" ry="17" fill="#FBFCF9"/>
        <ellipse cx="67" cy="42" rx="38" ry="12" fill="#C96A2E"/>
        <path d="m36 42 5-2m5 7 5-2m0-9 5 2m5 9 5-2m-3-11 5 2m5 11 5-2m8-5 5 2m-49-6 5 2m30-6 4 2" stroke="#F6B65E" stroke-width="3" stroke-linecap="round"/>
        <path d="M70 27q7-10 19-4 13 6 7 16-4 8-14 7-18 0-12-19" fill="#A44926"/>
        <path d="m77 27 12 9m-14-3 11 9" stroke="#EBA563" stroke-width="2"/>
        <circle cx="45" cy="33" r="7" fill="#4E9362"/><circle cx="38" cy="37" r="5" fill="#77AF5C"/>
        <path d="M104 35q12-4 10-18" stroke="#8697A8" stroke-width="3" fill="none" stroke-linecap="round"/>
        <path d="m51 19 3-11m10 9 2-12" stroke="#98B8C8" stroke-width="2" stroke-linecap="round"/>
      ''',
      'shop' =>
        '''
        <path d="m31 38 34-12 38 14-33 16Z" fill="#E6CFA8"/>
        <path d="m31 38 39 18 2 35-37-14Z" fill="url(#kraft)"/>
        <path d="m70 56 33-16-5 39-26 12Z" fill="#C19A66"/>
        <path d="m43 40-7-24q5-12 14 2l5 26" fill="#3B8B59"/>
        <path d="m45 38 1-26q8-12 15 3l-2 30" fill="#72A55C"/>
        <path d="m75 42 5-24 13 1 4 23-7 9Z" fill="#E5F4FC"/>
        <path d="m80 18 1-6 10 1 2 6Z" fill="#2476B6"/>
        <path d="m79 30 16 2 1 10-19-2Z" fill="#48B5E0"/>
        <path d="m58 42 2-24q8-11 15 0l-2 29" fill="#EEBA68"/>
        <path d="m64 24 6 3m-7 3 6 3m-7 3 6 3" stroke="#C89045" stroke-width="2" stroke-linecap="round"/>
        <circle cx="53" cy="48" r="10" fill="#E98B37"/>
        <path d="m52 37 5 1 3-5q-7-2-8 4" fill="#3F865A"/>
        <path d="M48 66v-9q0-10 11-7t11 17" fill="none" stroke="#8D704D" stroke-width="3"/>
      ''',
      'truck' =>
        '''
        <path d="m10 28 55-14 32 15-55 17Z" fill="#EFF6FC"/>
        <path d="M10 28v42l32 16V46Z" fill="#BDD2E6"/>
        <path d="m42 46 55-17v39L42 86Z" fill="url(#cargo)"/>
        <path d="m48 53 42-13m-42 20 42-13m-42 20 42-13" stroke="#8AAECB" stroke-width="1.5"/>
        <path d="m45 70 49-15v8L45 78Z" fill="#00BFAE"/>
        <path d="m97 42 17 6 13 18v16l-30 9Z" fill="url(#blue)"/>
        <path d="m101 48 10 4 10 14-20 6Z" fill="#193E60"/>
        <path d="m101 49 8 4 6 8-14 5Z" fill="#83C8E2"/>
        <path d="m121 72 5-2v6l-5 2Z" fill="#FFE7A0"/>
        <path d="m98 80 29-9v7l-29 9Z" fill="#164C7E"/>
        <ellipse cx="51" cy="83" rx="8" ry="11" fill="#183449"/>
        <ellipse cx="51" cy="83" rx="4" ry="6" fill="#C7DFED"/>
        <ellipse cx="113" cy="84" rx="7" ry="10" fill="#183449"/>
        <ellipse cx="113" cy="84" rx="3" ry="5" fill="#C7DFED"/>
      ''',
      _ =>
        '''
        <path d="m12 59 19-10 23-23 30-4 24 20 18 9v22L61 91 12 76Z" fill="url(#blue)"/>
        <path d="m31 49 25-21 26-2 22 18-43 14Z" fill="#A2D8EA"/>
        <path d="m39 48 19-16 1 20Z" fill="#204C71"/>
        <path d="m65 32 15-2 16 13-30 9Z" fill="#204C71"/>
        <path d="m69 33 9-1 11 9-20 6Z" fill="#639FBC"/>
        <path d="m62 61 64-18v26L62 87Z" fill="#1F75B5"/>
        <path d="m66 64 53-15v4L66 68Z" fill="#00CEBC"/>
        <path d="m16 63 12 5v5l-12-5Z" fill="#FFE5A3"/>
        <path d="m113 53 11-3v6l-11 3Z" fill="#FFF5CF"/>
        <path d="m16 75 19 7m33-2 50-14" stroke="#164C7E" stroke-width="3"/>
        <ellipse cx="37" cy="76" rx="8" ry="11" fill="#183449"/>
        <ellipse cx="37" cy="76" rx="4" ry="6" fill="#D4E7F0"/>
        <ellipse cx="105" cy="77" rx="8" ry="11" fill="#183449"/>
        <ellipse cx="105" cy="77" rx="4" ry="6" fill="#D4E7F0"/>
        <path d="m71 70 8-2" stroke="#D8F4F8" stroke-width="2" stroke-linecap="round"/>
      ''',
    };
    return ExcludeSemantics(
      child: SvgPicture.string(
        '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 140 108">
      <defs>
        <linearGradient id="blue" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#54B1DC"/><stop offset="1" stop-color="#2376B6"/></linearGradient>
        <linearGradient id="cargo" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#F2F8FC"/><stop offset="1" stop-color="#C2D9EA"/></linearGradient>
        <linearGradient id="kraft" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#F2D8AE"/><stop offset="1" stop-color="#CEA66F"/></linearGradient>
        <linearGradient id="bowl" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#24B9AE"/><stop offset="1" stop-color="#137B81"/></linearGradient>
      </defs>
      <ellipse cx="70" cy="94" rx="52" ry="5" fill="#29658E" opacity=".10"/>
      $shape</svg>''',
        width: width,
        height: width * .77,
      ),
    );
  }
}
