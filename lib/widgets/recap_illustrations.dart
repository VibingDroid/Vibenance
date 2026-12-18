import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Ilustraciones vectoriales estilo Stories para el Recap financiero.
/// Paleta luminosa azul eléctrico / cian vidrio / oro sobre fondos oscuros.
abstract final class RecapIllustrations {
  static Widget yearHero(int year, {double size = 168}) {
    final String s = year.toString().padLeft(4, '0');
    final String top = s.substring(0, 2);
    final String bot = s.substring(2, 4);
    final String svg =
        '''
<svg viewBox="0 0 220 170" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="yrGlow" x1="40" y1="15" x2="180" y2="155" gradientUnits="userSpaceOnUse">
      <stop stop-color="#00CED8"/>
      <stop offset="0.5" stop-color="#4374F8"/>
      <stop offset="1" stop-color="#8C38FF"/>
    </linearGradient>
  </defs>
  <circle cx="110" cy="88" r="68" fill="url(#yrGlow)" fill-opacity="0.18"/>
  <text x="110" y="80" text-anchor="middle" font-family="Georgia, serif" font-weight="700" font-size="68" fill="#FFFFFF" letter-spacing="-2">$top</text>
  <text x="110" y="144" text-anchor="middle" font-family="Georgia, serif" font-weight="700" font-size="68" fill="#FFFFFF" letter-spacing="-2">$bot</text>
  <path d="M40 54 L66 64 L54 78 Z" fill="#FDBA74"/>
  <path d="M152 48 L182 58 L168 74 Z" fill="#FDE047"/>
  <path d="M168 118 L186 126 L176 138 Z" fill="#38BDF8"/>
  <circle cx="46" cy="116" r="6" fill="#38BDF8"/>
  <circle cx="178" cy="92" r="5" fill="#F472B6"/>
  <circle cx="62" cy="32" r="4" fill="#FDE047"/>
  <circle cx="158" cy="28" r="3.5" fill="#A78BFA"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget balanceRocket({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="balBg" x1="20" y1="130" x2="180" y2="20" gradientUnits="userSpaceOnUse">
      <stop stop-color="#38BDF8"/>
      <stop offset="1" stop-color="#4ADE80"/>
    </linearGradient>
  </defs>
  <ellipse cx="100" cy="142" rx="58" ry="10" fill="#000000" fill-opacity="0.28"/>
  <rect x="34" y="96" width="24" height="40" rx="8" fill="#38BDF8" fill-opacity="0.42" stroke="#7DD3FC" stroke-width="2"/>
  <rect x="68" y="72" width="24" height="64" rx="8" fill="#38BDF8" fill-opacity="0.62" stroke="#7DD3FC" stroke-width="2"/>
  <rect x="102" y="48" width="24" height="88" rx="8" fill="#38BDF8" fill-opacity="0.82" stroke="#BAE6FD" stroke-width="2"/>
  <rect x="136" y="26" width="24" height="110" rx="8" fill="url(#balBg)" stroke="#DCFCE7" stroke-width="2"/>
  <path d="M30 82 L76 58 L112 38 L156 16" stroke="#FDE047" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M142 14 L158 15 L154 31" stroke="#FDE047" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget savingsCalendar({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="calGrad" x1="44" y1="28" x2="156" y2="136" gradientUnits="userSpaceOnUse">
      <stop stop-color="#00CED8"/>
      <stop offset="1" stop-color="#4374F8"/>
    </linearGradient>
  </defs>
  <ellipse cx="102" cy="144" rx="62" ry="9" fill="#000000" fill-opacity="0.28"/>
  <rect x="48" y="30" width="108" height="98" rx="16" fill="url(#calGrad)" stroke="#BAE6FD" stroke-width="2.5"/>
  <rect x="48" y="30" width="108" height="26" rx="16" fill="#0EA5E9"/>
  <rect x="72" y="18" width="10" height="24" rx="5" fill="#E0F2FE"/>
  <rect x="122" y="18" width="10" height="24" rx="5" fill="#E0F2FE"/>
  <rect x="64" y="68" width="18" height="14" rx="4" fill="#FFFFFF" fill-opacity="0.3"/>
  <rect x="92" y="68" width="18" height="14" rx="4" fill="#FFFFFF" fill-opacity="0.3"/>
  <rect x="120" y="68" width="18" height="14" rx="4" fill="#FFFFFF" fill-opacity="0.3"/>
  <rect x="64" y="92" width="18" height="14" rx="4" fill="#FFFFFF" fill-opacity="0.3"/>
  <rect x="92" y="92" width="18" height="14" rx="4" fill="#FDE047"/>
  <rect x="120" y="92" width="18" height="14" rx="4" fill="#FFFFFF" fill-opacity="0.3"/>
  <circle cx="46" cy="116" r="20" fill="#FDE047" stroke="#FEF9C3" stroke-width="3"/>
  <text x="46" y="123" text-anchor="middle" font-family="Georgia, serif" font-weight="700" font-size="22" fill="#0F172A">€</text>
  <circle cx="156" cy="122" r="15" fill="#4ADE80" stroke="#DCFCE7" stroke-width="2.5"/>
  <path d="M150 122 L154 126 L163 117" stroke="#0F172A" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget lowestSpendCart({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="cartCal" x1="55" y1="24" x2="165" y2="126" gradientUnits="userSpaceOnUse">
      <stop stop-color="#00CED8"/>
      <stop offset="0.55" stop-color="#4374F8"/>
      <stop offset="1" stop-color="#8C38FF"/>
    </linearGradient>
  </defs>
  <ellipse cx="100" cy="144" rx="62" ry="9" fill="#000000" fill-opacity="0.28"/>
  <rect x="64" y="24" width="98" height="92" rx="14" fill="url(#cartCal)" stroke="#93C5FD" stroke-width="2.5"/>
  <rect x="84" y="14" width="9" height="20" rx="4.5" fill="#E0F2FE"/>
  <rect x="132" y="14" width="9" height="20" rx="4.5" fill="#E0F2FE"/>
  <rect x="78" y="52" width="16" height="14" rx="3" fill="#FFFFFF" fill-opacity="0.28"/>
  <rect x="104" y="52" width="16" height="14" rx="3" fill="#FFFFFF" fill-opacity="0.28"/>
  <rect x="130" y="52" width="16" height="14" rx="3" fill="#FFFFFF" fill-opacity="0.28"/>
  <rect x="78" y="76" width="16" height="14" rx="3" fill="#4ADE80"/>
  <rect x="104" y="76" width="16" height="14" rx="3" fill="#FFFFFF" fill-opacity="0.28"/>
  <rect x="130" y="76" width="16" height="14" rx="3" fill="#FDA4AF"/>
  <circle cx="66" cy="102" r="18" fill="#FDE047" stroke="#FEF08A" stroke-width="2.5"/>
  <path d="M32 84 H46 L56 122 H108 L116 96 H52" stroke="#FFFFFF" stroke-width="4" stroke-linecap="round" stroke-linejoin="round" fill="#FFFFFF" fill-opacity="0.18"/>
  <circle cx="62" cy="134" r="6" fill="#E0F2FE"/>
  <circle cx="102" cy="134" r="6" fill="#E0F2FE"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget podium({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="p1" x1="82" y1="34" x2="120" y2="136" gradientUnits="userSpaceOnUse">
      <stop stop-color="#00CED8"/>
      <stop offset="1" stop-color="#4374F8"/>
    </linearGradient>
    <linearGradient id="p2" x1="38" y1="66" x2="76" y2="136" gradientUnits="userSpaceOnUse">
      <stop stop-color="#4374F8"/>
      <stop offset="1" stop-color="#8C38FF"/>
    </linearGradient>
  </defs>
  <ellipse cx="100" cy="144" rx="64" ry="9" fill="#000000" fill-opacity="0.28"/>
  <rect x="36" y="68" width="38" height="68" rx="10" fill="url(#p2)" stroke="#BAE6FD" stroke-width="2"/>
  <rect x="81" y="36" width="38" height="100" rx="10" fill="url(#p1)" stroke="#E0F2FE" stroke-width="2.5"/>
  <rect x="126" y="84" width="38" height="52" rx="10" fill="url(#p2)" stroke="#93C5FD" stroke-width="2"/>
  <circle cx="100" cy="22" r="16" fill="#FDE047" stroke="#FEF9C3" stroke-width="2.5"/>
  <text x="100" y="27" text-anchor="middle" font-family="sans-serif" font-weight="800" font-size="15" fill="#0F172A">1</text>
  <text x="55" y="108" text-anchor="middle" font-family="sans-serif" font-weight="800" font-size="18" fill="#E2E8F0">2</text>
  <text x="145" y="116" text-anchor="middle" font-family="sans-serif" font-weight="800" font-size="18" fill="#FDBA74">3</text>
</svg>
''';
    return _box(svg, size);
  }

  static Widget cardShopping({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="cardG" x1="28" y1="34" x2="172" y2="126" gradientUnits="userSpaceOnUse">
      <stop stop-color="#38BDF8"/>
      <stop offset="0.55" stop-color="#4374F8"/>
      <stop offset="1" stop-color="#8C38FF"/>
    </linearGradient>
  </defs>
  <ellipse cx="100" cy="144" rx="64" ry="9" fill="#000000" fill-opacity="0.28"/>
  <g transform="rotate(-8 100 82)">
    <rect x="30" y="38" width="136" height="86" rx="16" fill="url(#cardG)" stroke="#BAE6FD" stroke-width="2.5"/>
    <rect x="46" y="58" width="26" height="20" rx="5" fill="#FDE047"/>
    <rect x="46" y="92" width="56" height="7" rx="3.5" fill="#FFFFFF" fill-opacity="0.85"/>
    <rect x="46" y="105" width="34" height="6" rx="3" fill="#FFFFFF" fill-opacity="0.48"/>
    <circle cx="138" cy="102" r="10" fill="#F472B6" fill-opacity="0.85"/>
    <circle cx="150" cy="102" r="10" fill="#FDE047" fill-opacity="0.85"/>
  </g>
  <rect x="136" y="84" width="36" height="44" rx="6" fill="#C4B5FD" stroke="#FFFFFF" stroke-width="2"/>
  <path d="M146 84 C146 74 162 74 162 84" stroke="#FFFFFF" stroke-width="2.5" fill="none"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget storeReceipt({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="shopG" x1="46" y1="28" x2="154" y2="136" gradientUnits="userSpaceOnUse">
      <stop stop-color="#38BDF8"/>
      <stop offset="1" stop-color="#4F46E5"/>
    </linearGradient>
  </defs>
  <ellipse cx="100" cy="144" rx="58" ry="9" fill="#000000" fill-opacity="0.28"/>
  <rect x="48" y="52" width="104" height="82" rx="12" fill="url(#shopG)" stroke="#BAE6FD" stroke-width="2.5"/>
  <path d="M40 54 L52 28 H148 L160 54 Z" fill="#FDE047" stroke="#FEF9C3" stroke-width="2"/>
  <rect x="84" y="92" width="32" height="42" rx="6" fill="#0F172A" fill-opacity="0.42" stroke="#E0F2FE" stroke-width="2"/>
  <rect x="60" y="68" width="20" height="16" rx="4" fill="#FFFFFF" fill-opacity="0.4"/>
  <rect x="120" y="68" width="20" height="16" rx="4" fill="#FFFFFF" fill-opacity="0.4"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget dailyPulse({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="pulseG" x1="34" y1="24" x2="166" y2="136" gradientUnits="userSpaceOnUse">
      <stop stop-color="#00CED8"/>
      <stop offset="1" stop-color="#4374F8"/>
    </linearGradient>
  </defs>
  <circle cx="100" cy="80" r="58" fill="url(#pulseG)" fill-opacity="0.26" stroke="#7DD3FC" stroke-width="2.5"/>
  <circle cx="100" cy="80" r="42" fill="url(#pulseG)" fill-opacity="0.45"/>
  <path d="M36 82 H68 L82 52 L98 108 L114 66 L126 82 H164" stroke="#FDE047" stroke-width="5.5" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget shieldPersona({double size = 160}) {
    const String svg = '''
<svg viewBox="0 0 200 160" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="shG" x1="48" y1="20" x2="152" y2="148" gradientUnits="userSpaceOnUse">
      <stop stop-color="#00CED8"/>
      <stop offset="0.5" stop-color="#4374F8"/>
      <stop offset="1" stop-color="#8C38FF"/>
    </linearGradient>
  </defs>
  <ellipse cx="100" cy="146" rx="46" ry="8" fill="#000000" fill-opacity="0.28"/>
  <path d="M100 18 L154 40 V84 C154 118 129 138 100 148 C71 138 46 118 46 84 V40 Z" fill="url(#shG)" stroke="#BAE6FD" stroke-width="3"/>
  <path d="M79 84 L94 99 L124 66" stroke="#FDE047" stroke-width="7.5" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
''';
    return _box(svg, size);
  }

  static Widget _box(String svg, double size) => SizedBox(
    width: size * 1.25,
    height: size,
    child: SvgPicture.string(svg, fit: BoxFit.contain),
  );
}
