import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../api/api_client.dart' show ApiException;
import '../api/app_scope.dart';
import '../api/auth_repository.dart';
import '../api/whatsapp_display_name.dart';
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../utils/invoice_pdf.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart' show appToast, kInAppPayments;
import '../widgets/eva_brand.dart';
import '../widgets/profile_photo.dart';
import '../widgets/profile_sheets.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import 'package:image_picker/image_picker.dart';
import 'catalog_orders_screen.dart' show saveExportFile;

/// One-shot deep-link target for the Profile sub-tab. Set this (e.g. to the
/// Subscription index) just before navigating to the Profile route; the screen
/// consumes and clears it on open. See [ProfileTab].
int? kProfileInitialTab;

/// Profile sub-tab indices, for callers that deep-link into a specific tab.
class ProfileTab {
  static const account = 0;
  static const team = 1;
  static const password = 2;
  static const pricing = 3;
  static const subscription = 4;
  static const transactions = 5;
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _Member {
  final String id;
  final String name;
  final String countryCode;
  final String mobile;
  final String role;

  _Member({required this.id, required this.name, required this.countryCode, required this.mobile, required this.role});

  String get initial => name.isEmpty ? '?' : name.characters.first.toUpperCase();
  String get fullNumber => '+$countryCode$mobile';
  Color get color {
    final hash = id.hashCode;
    final colors = [AppColors.evaGreenDeep, AppColors.info, const Color(0xFF8E24AA), const Color(0xFFD81B60), const Color(0xFFE65100), const Color(0xFF00ACC1)];
    return colors[hash % colors.length];
  }
}

class _ProfileScreenState extends State<ProfileScreen> {
  int _tab = 0;
  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _userAttr;

  // WhatsApp Display Name card (GET /users/profile/display-name).
  WhatsAppDisplayName? _displayName;
  bool _displayNameRequested = false;
  bool _displayNameLoading = true; // until the first answer
  bool _displayStatusLoading = false;
  Future<List<Map<String, dynamic>>>? _invoices;
  UserPlan? _plan;
  bool _planRequested = false;

  final ScrollController _tabScrollController = ScrollController();

  void _scrollToTab(int index) {
    if (_tabScrollController.hasClients) {
      double targetOffset = 0.0;
      if (index >= 3) {
        targetOffset = (index - 2) * 110.0;
      }
      _tabScrollController.animateTo(targetOffset, duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
    }
  }

  @override
  void initState() {
    super.initState();
    // Consume a one-shot deep-link tab (e.g. dashboard "Renew Now" → Subscription).
    final t = kProfileInitialTab;
    if (t != null) {
      _tab = t;
      kProfileInitialTab = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToTab(_tab);
    });
  }

  @override
  void dispose() {
    _tabScrollController.dispose();
    super.dispose();
  }

  // Mutable team (loaded from API).
  List<_Member>? _team;
  bool _teamLoading = false;
  // Editable profile overrides.
  String? _editName, _editEmail;
  List<Map<String, dynamic>>? _countries;
  Map<String, dynamic>? _selectedCountry;
  bool _countriesLoading = false;
  int _txnPage = 1;
  final Set<String> _expandedTxns = {};
  static const int _txnPageSize = 5;

  Future<void> _loadCountries() async {
    if (_countriesLoading) return;
    setState(() => _countriesLoading = true);
    try {
      final authRepo = AppScope.of(context).auth;
      final list = await authRepo.fetchCountries();
      if (mounted) {
        setState(() {
          _countries = list;
          final indiaIdx = list.indexWhere((c) => (c['name'] ?? '').toString().toLowerCase() == 'india');
          _selectedCountry = indiaIdx != -1 ? list[indiaIdx] : (list.isNotEmpty ? list.first : null);
          _countriesLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _countriesLoading = false);
        _snack('Failed to load countries: $e');
      }
    }
  }

  List<_Member> get team => _team ?? [];

  Future<void> _loadTeam() async {
    if (_teamLoading) return;
    setState(() => _teamLoading = true);
    try {
      final authRepo = AppScope.of(context).auth;
      final members = await authRepo.fetchTeamMembers();
      if (mounted) {
        setState(() {
          _team = members.map((m) {
            return _Member(
              id: (m['_id'] ?? m['id'] ?? '').toString(),
              name: (m['name'] ?? '').toString(),
              countryCode: (m['countryCode'] ?? '91').toString(),
              mobile: (m['mobile'] ?? '').toString(),
              role: (m['role'] ?? '').toString(),
            );
          }).toList();
          _teamLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _teamLoading = false);
        _snack('Failed to load team: $e');
      }
    }
  }

  Future<void> _handleRefresh() async {
    final svc = AppScope.of(context);
    try {
      final p = await svc.auth.fetchProfile();
      final attr = await svc.auth.fetchUserAttr();
      if (mounted) {
        setState(() {
          _profile = p;
          _userAttr = attr;
        });
      }
    } catch (_) {}

    await _loadDisplayName();
    await _loadTeam();
    await _loadCountries();

    try {
      final txns = await svc.auth.fetchWalletTransactions();
      if (mounted) {
        setState(() {
          _invoices = Future.value(txns);
        });
      }
    } catch (_) {}

    try {
      final plan = await svc.auth.fetchUserPlan();
      if (mounted) {
        setState(() {
          _plan = plan;
        });
      }
    } catch (_) {}
  }

  static const Map<int, int> _countryLengths = {
    91: 10, // India
    93: 9, // Afghanistan
    355: 9, // Albania
    213: 9, // Algeria
    1684: 7, // American Samoa
    376: 6, // Andorra
    244: 9, // Angola
    1264: 7, // Anguilla
    672: 6, // Antarctica
    1268: 7, // Antigua and Barbuda
    54: 10, // Argentina
    374: 8, // Armenia
    297: 7, // Aruba
    61: 9, // Australia
    43: 10, // Austria
    994: 9, // Azerbaijan
    1242: 7, // Bahamas
    973: 8, // Bahrain
    880: 10, // Bangladesh
    1246: 7, // Barbados
    375: 9, // Belarus
    32: 9, // Belgium
    501: 7, // Belize
    229: 8, // Benin
    1441: 7, // Bermuda
    975: 8, // Bhutan
    591: 8, // Bolivia
    387: 8, // Bosnia and Herzegovina
    267: 7, // Botswana
    55: 11, // Brazil
    246: 7, // British Indian Ocean Territory
    1284: 7, // British Virgin Islands
    673: 7, // Brunei
    359: 9, // Bulgaria
    226: 8, // Burkina Faso
    257: 8, // Burundi
    855: 9, // Cambodia
    237: 9, // Cameroon
    1: 10, // USA/Canada
    238: 7, // Cape Verde
    1345: 7, // Cayman Islands
    236: 8, // Central African Republic
    235: 9, // Chad
    56: 9, // Chile
    86: 11, // China
    57: 10, // Colombia
    269: 7, // Comoros
    682: 5, // Cook Islands
    506: 8, // Costa Rica
    385: 9, // Croatia
    53: 8, // Cuba
    599: 7, // Curacao
    357: 8, // Cyprus
    420: 9, // Czech Republic
    243: 9, // Congo (DRC)
    45: 8, // Denmark
    253: 6, // Djibouti
    1767: 7, // Dominica
    1809: 10, // Dominican Republic
    670: 8, // East Timor
    593: 9, // Ecuador
    20: 10, // Egypt
    503: 8, // El Salvador
    240: 9, // Equatorial Guinea
    291: 7, // Eritrea
    372: 7, // Estonia
    251: 9, // Ethiopia
    500: 5, // Falkland Islands
    298: 6, // Faroe Islands
    679: 7, // Fiji
    358: 10, // Finland
    33: 9, // France
    241: 9, // Gabon
    220: 7, // Gambia
    995: 9, // Georgia
    49: 10, // Germany
    233: 9, // Ghana
    350: 8, // Gibraltar
    30: 10, // Greece
    299: 6, // Greenland
    1473: 7, // Grenada
    1671: 7, // Guam
    502: 8, // Guatemala
    224: 9, // Guinea
    245: 9, // Guinea-Bissau
    592: 7, // Guyana
    509: 8, // Haiti
    504: 8, // Honduras
    852: 8, // Hong Kong
    36: 9, // Hungary
    354: 7, // Iceland
    62: 10, // Indonesia
    98: 10, // Iran
    964: 10, // Iraq
    353: 9, // Ireland
    972: 9, // Israel
    39: 10, // Italy
    225: 8, // Ivory Coast
    1876: 7, // Jamaica
    81: 10, // Japan
    962: 9, // Jordan
    7: 10, // Kazakhstan/Russia
    254: 9, // Kenya
    686: 8, // Kiribati
    383: 9, // Kosovo
    850: 17, // Korea
    965: 8, // Kuwait
    996: 9, // Kyrgyzstan
    856: 8, // Laos
    371: 8, // Latvia
    961: 8, // Lebanon
    266: 8, // Lesotho
    231: 9, // Liberia
    218: 9, // Libya
    423: 7, // Liechtenstein
    370: 8, // Lithuania
    352: 9, // Luxembourg
    853: 8, // Macau
    389: 8, // Macedonia
    261: 9, // Madagascar
    265: 9, // Malawi
    60: 10, // Malaysia
    960: 7, // Maldives
    223: 8, // Mali
    356: 8, // Malta
    692: 7, // Marshall Islands
    222: 8, // Mauritania
    230: 8, // Mauritius
    262: 9, // Reunion
    52: 10, // Mexico
    691: 7, // Micronesia
    373: 8, // Moldova
    377: 9, // Monaco
    976: 8, // Mongolia
    382: 9, // Montenegro
    1664: 7, // Montserrat
    212: 9, // Morocco
    258: 9, // Mozambique
    95: 9, // Myanmar
    264: 8, // Namibia
    977: 10, // Nepal
    31: 9, // Netherlands
    687: 6, // New Caledonia
    64: 10, // New Zealand
    505: 8, // Nicaragua
    227: 8, // Niger
    234: 10, // Nigeria
    47: 8, // Norway
    968: 8, // Oman
    92: 10, // Pakistan
    680: 7, // Palau
    507: 8, // Panama
    675: 8, // Papua New Guinea
    595: 9, // Paraguay
    51: 9, // Peru
    63: 10, // Philippines
    48: 9, // Poland
    351: 9, // Portugal
    974: 8, // Qatar
    40: 10, // Romania
    250: 9, // Rwanda
    590: 9, // Saint Martin
    966: 9, // Saudi Arabia
    221: 9, // Senegal
    381: 9, // Serbia
    248: 7, // Seychelles
    232: 9, // Sierra Leone
    65: 8, // Singapore
    421: 9, // Slovakia
    386: 9, // Slovenia
    677: 7, // Solomon Islands
    27: 9, // South Africa
    82: 10, // South Korea
    94: 9, // Sri Lanka
    46: 9, // Sweden
    41: 9, // Switzerland
    963: 9, // Syria
    886: 10, // Taiwan
    255: 9, // Tanzania
    66: 9, // Thailand
    228: 8, // Togo
    676: 7, // Tonga
    1868: 7, // Trinidad and Tobago
    216: 8, // Tunisia
    90: 10, // Turkey
    993: 8, // Turkmenistan
    256: 9, // Uganda
    380: 9, // Ukraine
    971: 9, // UAE
    44: 10, // UK
    598: 9, // Uruguay
    998: 9, // Uzbekistan
    678: 7, // Vanuatu
    58: 10, // Venezuela
    84: 10, // Vietnam
    260: 9, // Zambia
    263: 9, // Zimbabwe
  };

  static const Map<int, String> _countryNames = {
    91: "India",
    93: "Afghanistan",
    355: "Albania",
    213: "Algeria",
    1684: "American Samoa",
    376: "Andorra",
    244: "Angola",
    1264: "Anguilla",
    672: "Antarctica",
    1268: "Antigua and Barbuda",
    54: "Argentina",
    374: "Armenia",
    297: "Aruba",
    61: "Australia",
    43: "Austria",
    994: "Azerbaijan",
    1242: "Bahamas",
    973: "Bahrain",
    880: "Bangladesh",
    1246: "Barbados",
    375: "Belarus",
    32: "Belgium",
    501: "Belize",
    229: "Benin",
    1441: "Bermuda",
    975: "Bhutan",
    591: "Bolivia",
    387: "Bosnia and Herzegovina",
    267: "Botswana",
    55: "Brazil",
    246: "British Indian Ocean Territory",
    1284: "British Virgin Islands",
    673: "Brunei",
    359: "Bulgaria",
    226: "Burkina Faso",
    257: "Burundi",
    855: "Cambodia",
    237: "Cameroon",
    1: "USA/Canada",
    238: "Cape Verde",
    1345: "Cayman Islands",
    236: "Central African Republic",
    235: "Chad",
    56: "Chile",
    86: "China",
    57: "Colombia",
    269: "Comoros",
    682: "Cook Islands",
    506: "Costa Rica",
    385: "Croatia",
    53: "Cuba",
    599: "Curacao",
    357: "Cyprus",
    420: "Czech Republic",
    243: "Congo (DRC)",
    45: "Denmark",
    253: "Djibouti",
    1767: "Dominica",
    1809: "Dominican Republic",
    670: "East Timor",
    593: "Ecuador",
    20: "Egypt",
    503: "El Salvador",
    240: "Equatorial Guinea",
    291: "Eritrea",
    372: "Estonia",
    251: "Ethiopia",
    500: "Falkland Islands",
    298: "Faroe Islands",
    679: "Fiji",
    358: "Finland",
    33: "France",
    241: "Gabon",
    220: "Gambia",
    995: "Georgia",
    49: "Germany",
    233: "Ghana",
    350: "Gibraltar",
    30: "Greece",
    299: "Greenland",
    1473: "Grenada",
    1671: "Guam",
    502: "Guatemala",
    224: "Guinea",
    245: "Guinea-Bissau",
    592: "Guyana",
    509: "Haiti",
    504: "Honduras",
    852: "Hong Kong",
    36: "Hungary",
    354: "Iceland",
    62: "Indonesia",
    98: "Iran",
    964: "Iraq",
    353: "Ireland",
    972: "Israel",
    39: "Italy",
    225: "Ivory Coast",
    1876: "Jamaica",
    81: "Japan",
    962: "Jordan",
    7: "Kazakhstan/Russia",
    254: "Kenya",
    686: "Kiribati",
    383: "Kosovo",
    850: "Korea",
    965: "Kuwait",
    996: "Kyrgyzstan",
    856: "Laos",
    371: "Latvia",
    961: "Lebanon",
    266: "Lesotho",
    231: "Liberia",
    218: "Libya",
    423: "Liechtenstein",
    370: "Lithuania",
    352: "Luxembourg",
    853: "Macau",
    389: "Macedonia",
    261: "Madagascar",
    265: "Malawi",
    60: "Malaysia",
    960: "Maldives",
    223: "Mali",
    356: "Malta",
    692: "Marshall Islands",
    222: "Mauritania",
    230: "Mauritius",
    262: "Reunion",
    52: "Mexico",
    691: "Micronesia",
    373: "Moldova",
    377: "Monaco",
    976: "Mongolia",
    382: "Montenegro",
    1664: "Montserrat",
    212: "Morocco",
    258: "Mozambique",
    95: "Myanmar",
    264: "Namibia",
    977: "Nepal",
    31: "Netherlands",
    687: "New Caledonia",
    64: "New Zealand",
    505: "Nicaragua",
    227: "Niger",
    234: "Nigeria",
    47: "Norway",
    968: "Oman",
    92: "Pakistan",
    680: "Palau",
    507: "Panama",
    675: "Papua New Guinea",
    595: "Paraguay",
    51: "Peru",
    63: "Philippines",
    48: "Poland",
    351: "Portugal",
    974: "Qatar",
    40: "Romania",
    250: "Rwanda",
    590: "Saint Martin",
    966: "Saudi Arabia",
    221: "Senegal",
    381: "Serbia",
    248: "Seychelles",
    232: "Sierra Leone",
    65: "Singapore",
    421: "Slovakia",
    386: "Slovenia",
    677: "Solomon Islands",
    27: "South Africa",
    82: "South Korea",
    94: "Sri Lanka",
    46: "Sweden",
    41: "Switzerland",
    963: "Syria",
    886: "Taiwan",
    255: "Tanzania",
    66: "Thailand",
    228: "Togo",
    676: "Tonga",
    1868: "Trinidad and Tobago",
    216: "Tunisia",
    90: "Turkey",
    993: "Turkmenistan",
    256: "Uganda",
    380: "Ukraine",
    971: "UAE",
    44: "UK",
    598: "Uruguay",
    998: "Uzbekistan",
    678: "Vanuatu",
    58: "Venezuela",
    84: "Vietnam",
    260: "Zambia",
    263: "Zimbabwe",
  };

  static final List<Map<String, dynamic>> _countryCodesList = _countryLengths.keys.map((code) {
    return <String, dynamic>{'code': code.toString(), 'name': _countryNames[code] ?? 'Unknown', 'label': '+$code (${_countryNames[code] ?? 'Unknown'})'};
  }).toList()..sort((a, b) => a['name'].toString().compareTo(b['name'].toString()));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final svc = AppScope.of(context);
    _profile ??= svc.session.profile;
    svc.auth
        .fetchProfile()
        .then((p) {
          if (mounted) setState(() => _profile = p);
        })
        .catchError((_) {});
    svc.auth
        .fetchUserAttr()
        .then((attr) {
          if (mounted) setState(() => _userAttr = attr);
        })
        .catchError((_) {});
    if (!_displayNameRequested) _loadDisplayName();
    if (_team == null && !_teamLoading) {
      _loadTeam();
    }
    if (_countries == null && !_countriesLoading) {
      _loadCountries();
    }
    // Resolve to [] on failure so the future never has an unhandled rejection
    // (the Transactions FutureBuilder may not be mounted when it completes).
    _invoices ??= svc.auth.fetchWalletTransactions().catchError((_) => <Map<String, dynamic>>[]);
    if (!_planRequested) {
      _planRequested = true;
      svc.auth
          .fetchUserPlan()
          .then((p) {
            if (mounted) setState(() => _plan = p);
          })
          .catchError((_) {});
    }
  }

  static const _monthAbbr = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String _fmtDate(DateTime d) => '${d.day} ${_monthAbbr[d.month - 1]} ${d.year}';

  void _snack(String m) => appToast(context, m);

  String get _name => _editName ?? (_profile?['name'] ?? _profile?['username'] ?? AppScope.sessionOf(context).username ?? 'User').toString();
  String get _email => _editEmail ?? (_profile?['email'] ?? AppScope.sessionOf(context).email ?? '').toString();
  static const _tabs = ['Account', 'Team', 'Password', 'Pricing', 'Subscription', 'Transactions'];

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    final mq = MediaQuery.of(context);
    final topPad = mq.padding.top;
    final bottomPad = mq.padding.bottom;
    final company = (_userAttr?['companyName'] ?? _profile?['company'] ?? '').toString().trim();
    // The prototype's profile: the header, the profile card overlapping its
    // bottom by 48px, the tab chips and the panel — all in one scroll.
    return RefreshIndicator(
      onRefresh: _handleRefresh,
      color: AppColors.evaGreen,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: bottomPad + 30),
        children: [
          Stack(
            children: [
              GreenHeaderBar(
                title: 'Profile',
                leading: GlassIconButton(icon: Icons.menu_rounded, onTap: nav.openDrawer, tooltip: 'Menu'),
                overlap: false,
                bottomPadding: 58,
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, topPad + 62, 16, 0),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: _cardDeco(),
                  child: Row(
                    children: [
                      _ProfileLogo(
                        size: 60,
                        imageUrl: (_profile?['profile_picture_url'] ?? _profile?['whatsAppDisplayImage'])?.toString(),
                        initials: _initials(company.isNotEmpty ? company : _name),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.display(size: 18, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink, height: 1.2),
                            ),
                            const SizedBox(height: 1),
                            Text(_email, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
                            if (company.isNotEmpty) ...[const SizedBox(height: 4), ProtoPill(company, pal: (AppColors.evaGreen50, AppColors.evaGreenDark))],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 34,
            child: ListView.separated(
              controller: _tabScrollController,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _tabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => _tabChip(i),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _panel(nav)),
          ),
        ],
      ),
    );
  }

  static String _initials(String n) {
    final w = n.trim().split(RegExp(r'\s+')).where((x) => RegExp(r'[A-Za-z]').hasMatch(x)).toList();
    if (w.isEmpty) return '';
    return (w[0][0] + (w.length > 1 ? w[1][0] : '')).toUpperCase();
  }

  /// `.chip`: the prototype's profile tabs (selected = green gradient).
  Widget _tabChip(int i) {
    return ProtoChip(
      label: _tabs[i],
      selected: i == _tab,
      onTap: () {
        setState(() => _tab = i);
        _scrollToTab(i);
      },
    );
  }

  List<Widget> _panel(AppNav nav) {
    switch (_tab) {
      case 1:
        return _teamPanel();
      case 2:
        return _passwordPanel();
      case 3:
        return _pricingPanel(nav);
      case 4:
        return _subscriptionPanel();
      case 5:
        return _transactionsPanel();
      default:
        return _accountPanel();
    }
  }

  String _mapVertical(String? v) {
    if (v == null || v.isEmpty) return '—';
    const options = {
      'AUTO': 'Automotive',
      'BEAUTY': 'Beauty, Spa, and Salon',
      'APPAREL': 'Clothing',
      'EDU': 'Education',
      'ENTERTAIN': 'Entertainment',
      'EVENT_PLAN': 'Event Planning and Services',
      'FINANCE': 'Finance and Banking',
      'GROCERY': 'Food and Groceries',
      'GOVT': 'Public Service',
      'HOTEL': 'Hotel and Lodging',
      'HEALTH': 'Medical and Health',
      'NONPROFIT': 'Charity',
      'PROF_SERVICES': 'Professional Services',
      'RETAIL': 'Shopping and Retail',
      'TRAVEL': 'Travel and Transportation',
      'RESTAURANT': 'Restaurant',
      'NOT_A_BIZ': 'Not a Business',
      'UNDEFINED': 'Undefined',
      'OTHER': 'Other',
    };
    return options[v.toUpperCase()] ?? v;
  }

  String _parseAndFmtDate(String? isoString) {
    if (isoString == null || isoString.isEmpty) return '—';
    try {
      final dt = DateTime.parse(isoString);
      return _fmtDate(dt);
    } catch (_) {
      return isoString;
    }
  }

  /// `kv()`: muted label left, bold value right; hairlines between rows.
  Widget _profileField(String label, dynamic value, IconData icon, {bool first = false, Widget? customValue}) {
    return Container(
      decoration: BoxDecoration(
        border: first ? null : const Border(top: BorderSide(color: AppColors.line2)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.topRight,
              child:
                  customValue ??
                  Text(
                    (value ?? '—').toString(),
                    textAlign: TextAlign.right,
                    style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink, height: 1.3),
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
      ),
    );
  }

  Widget _statusBadge(String status) {
    final isActive = status.toLowerCase() == 'active' || status.toLowerCase() == 'live';
    return ProtoPill('● ${status[0].toUpperCase()}${status.substring(1)}', pal: isActive ? ProtoPal.green : ProtoPal.red);
  }

  /// `card()`: white, padding 16.
  Widget _pCard({required Widget child}) => Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: _cardDeco(), child: child);

  // ---------------- Account ----------------
  List<Widget> _accountPanel() {
    if (_profile == null || _userAttr == null) {
      return [const SkeletonDetail(rows: 8, padding: EdgeInsets.zero)];
    }

    final pName = _userAttr?['username'] ?? _profile?['name'] ?? _profile?['username'] ?? AppScope.sessionOf(context).username ?? '—';
    final pEmail = _profile?['email'] ?? '—';
    final pDesc = _profile?['description'] ?? '—';
    final about = (_profile?['about'] ?? _profile?['whatsAppAbout'] ?? '').toString().trim();

    String pWebsite = '—';
    final rawWebsites = _profile?['websites'] ?? _profile?['website'];
    if (rawWebsites is List) {
      pWebsite = rawWebsites.isNotEmpty ? rawWebsites.first.toString() : '—';
    } else if (rawWebsites != null) {
      pWebsite = rawWebsites.toString();
    }
    if (pWebsite.startsWith('[') && pWebsite.endsWith(']')) {
      pWebsite = pWebsite.substring(1, pWebsite.length - 1).trim();
    }

    final pVertical = _mapVertical(_profile?['vertical']);
    final pAddress = _profile?['address'] ?? '—';

    return [
      // Card 1: WhatsApp Profile
      _pCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _ProfileLogo(
                  size: 52,
                  imageUrl: (_profile?['profile_picture_url'] ?? _profile?['whatsAppDisplayImage'])?.toString(),
                  initials: _initials((_userAttr?['companyName'] ?? _profile?['company'] ?? pName).toString()),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pName.toString(),
                        style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(pEmail.toString(), style: ProtoText.t3()),
                    ],
                  ),
                ),
                Material(
                  color: AppColors.evaGreen50,
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: _editProfile,
                    customBorder: const CircleBorder(),
                    child: const SizedBox(width: 36, height: 36, child: Icon(Icons.edit_outlined, size: 16, color: AppColors.evaGreen)),
                  ),
                ),
              ],
            ),
            if (about.isNotEmpty) ...[const SizedBox(height: 10), Text('“$about”', style: ProtoText.t2().copyWith(fontStyle: FontStyle.italic))],
            const SizedBox(height: 10),
            _profileField('Description', pDesc, Icons.description_outlined, first: true),
            _profileField('Website', pWebsite, Icons.language_rounded),
            _profileField('Business Vertical', pVertical, Icons.business_center_outlined),
            _profileField('Address', pAddress, Icons.location_on_outlined),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // WhatsApp Display Name (web: under the profile card)
      _displayNameCard(),
      const SizedBox(height: 12),

      // Card 2: Account Details
      _pCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardHeader('Account Details', Icons.person_outline_rounded),
            _profileField(
              'Account Status',
              null,
              Icons.info_outline_rounded,
              first: true,
              customValue: _statusBadge(_userAttr?['connectionStatus']?.toString() ?? 'Active'),
            ),
            _profileField('Primary Contact Name', _userAttr?['username'], Icons.account_circle_outlined),
            _profileField('Creation Date', _parseAndFmtDate(_userAttr?['createdAt']?.toString()), Icons.calendar_today_rounded),
            _profileField('WhatsApp API No', _userAttr?['businessWhatsappNumber'], Icons.phone_android_rounded),
            _profileField('Activation Date', _parseAndFmtDate(_userAttr?['createdAt']?.toString()), Icons.watch_later_outlined),
            _profileField('Primary Contact Mobile', _userAttr?['mobileNumber'], Icons.phone_outlined),
            _profileField('Reseller ID', _userAttr?['resellerId'] ?? 'N/A', Icons.verified_user_outlined),
            _profileField('Primary Contact Email', _userAttr?['email'], Icons.mail_outline_rounded),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // Card 3: Company Details
      _pCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardHeader('Company Details', Icons.business_outlined),
            _profileField('Company Name', _userAttr?['companyName'] ?? 'N/A', Icons.apartment_rounded, first: true),
            _profileField('Legal Business Name', _userAttr?['Companybuisnessname'] ?? 'N/A', Icons.gavel_rounded),
            _profileField('Address', _userAttr?['Address'] ?? 'N/A', Icons.location_on_outlined),
            _profileField('State', _userAttr?['State'] ?? 'N/A', Icons.map_outlined),
            _profileField('City', _userAttr?['City'] ?? 'N/A', Icons.location_city_rounded),
            _profileField('Zip', _userAttr?['Zip'] ?? 'N/A', Icons.pin_drop_outlined),
            _profileField('Company Website', _userAttr?['companywebsite'] ?? 'N/A', Icons.web_rounded),
            _profileField('Country', _userAttr?['Country'] ?? 'N/A', Icons.flag_outlined),
            _profileField('GST No', _userAttr?['gstno'] ?? 'N/A', Icons.credit_card_rounded),
          ],
        ),
      ),
    ];
  }

  // ---------------- WhatsApp Display Name ----------------
  Future<void> _loadDisplayName() async {
    _displayNameRequested = true;
    final auth = AppScope.of(context).auth;
    try {
      final d = await auth.fetchDisplayName();
      if (mounted) setState(() => _displayName = d);
    } catch (_) {
      // Shown as "Not provided", as the web does when the lookup fails.
    } finally {
      if (mounted) setState(() => _displayNameLoading = false);
    }
  }

  static (Color, Color) _displayNamePal(String status) => switch (WhatsAppDisplayName.tone(status)) {
        DisplayNameTone.approved => ProtoPal.green,
        DisplayNameTone.declined => ProtoPal.red,
        DisplayNameTone.pending => ProtoPal.amber,
      };

  Widget _displayNamePill(String status) =>
      ProtoPill(WhatsAppDisplayName.statusLabel(status), pal: _displayNamePal(status));

  String _errorText(Object e, String fallback) =>
      e is ApiException && e.message.trim().isNotEmpty && !e.message.startsWith('Request failed') ? e.message : fallback;

  /// my.askeva.io's "Whatsapp Display Name" card: the name with its review
  /// status, an edit button, and (with a Meta token) a status lookup.
  Widget _displayNameCard() {
    final d = _displayName;
    final name = d?.displayName ?? '';
    final status = d?.nameStatus ?? '';
    final locked = _userAttr?['businessWhatsappNumber']?.toString() == WhatsAppDisplayName.lockedNumber;
    final canEdit = !locked && !_displayNameLoading;
    return _pCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'WhatsApp Display Name',
                        style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Tooltip(
                      message: WhatsAppDisplayName.info,
                      triggerMode: TooltipTriggerMode.tap,
                      showDuration: Duration(seconds: 5),
                      child: Icon(Icons.help_outline_rounded, size: 17, color: AppColors.ink3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Opacity(
                opacity: canEdit ? 1 : 0.45,
                child: Material(
                  color: AppColors.evaGreen50,
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: canEdit ? _editDisplayName : null,
                    customBorder: const CircleBorder(),
                    child: const Tooltip(
                      message: 'Edit Display Name',
                      child: SizedBox(width: 36, height: 36, child: Icon(Icons.edit_outlined, size: 16, color: AppColors.evaGreen)),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _profileField(
            'Display Name',
            null,
            Icons.sell_outlined,
            first: true,
            customValue: Text(
              _displayNameLoading ? 'Loading...' : (name.isEmpty ? 'Not provided' : name),
              textAlign: TextAlign.right,
              style: AppText.sans(
                size: 13,
                weight: name.isEmpty ? FontWeight.w500 : FontWeight.w800,
                color: name.isEmpty ? AppColors.ink3 : AppColors.ink,
                height: 1.3,
              ),
            ),
          ),
          if (!_displayNameLoading && (status.isNotEmpty || d?.hasMetaToken == true))
            _profileField(
              'Status',
              null,
              Icons.verified_outlined,
              customValue: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (status.isNotEmpty) Flexible(child: _displayNamePill(status)),
                  if (d?.hasMetaToken == true) ...[
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'View Display Name Status',
                      child: Material(
                        color: AppColors.evaGreen,
                        shape: const CircleBorder(),
                        child: InkWell(
                          onTap: _displayStatusLoading ? null : _showDisplayNameStatus,
                          customBorder: const CircleBorder(),
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: _displayStatusLoading
                                ? const Padding(
                                    padding: EdgeInsets.all(7),
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.sync_rounded, size: 16, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// The web's inline edit, as a sheet: Save asks "Confirm Display Name",
  /// then PATCH /users/profile/display-name sends it to Meta for review.
  void _editDisplayName() {
    final auth = AppScope.of(context).auth;
    final controller = TextEditingController(text: _displayName?.displayName ?? '');
    var saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          Future<void> save() async {
            final value = controller.text.trim();
            if (value.isEmpty) {
              appToast(ctx, 'Display name is required.', isError: true);
              return;
            }
            final ok = await _confirmDisplayName(ctx, value);
            if (ok != true || !ctx.mounted) return;
            setSt(() => saving = true);
            try {
              await auth.updateDisplayName(value);
              if (ctx.mounted) Navigator.of(ctx).pop();
              if (mounted) appToast(context, 'Display name submitted for review.', isSuccess: true);
              _loadDisplayName();
            } catch (e) {
              if (ctx.mounted) {
                appToast(ctx, _errorText(e, 'Failed to update display name.'), isError: true);
                setSt(() => saving = false);
              }
            }
          }

          return Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ProtoSheetHandle(),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Edit Display Name',
                          style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                        ),
                      ),
                      ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(ctx).pop()),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(WhatsAppDisplayName.info, style: ProtoText.t3()),
                  const SizedBox(height: 16),
                  Text.rich(
                    TextSpan(children: [
                      const TextSpan(text: 'Display Name'),
                      TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.danger)),
                    ]),
                    style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    maxLength: 100,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => saving ? null : save(),
                    style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                    decoration: InputDecoration(
                      hintText: 'Business display name',
                      hintStyle: AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink4),
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.line, width: 1.5),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ProtoButton.soft('Cancel', block: true, onTap: saving ? null : () => Navigator.of(ctx).pop()),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ProtoButton('Save', block: true, busy: saving, onTap: saving ? null : save),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// The web's "Confirm Display Name" check before the name goes to Meta.
  Future<bool?> _confirmDisplayName(BuildContext ctx, String value) => showDialog<bool>(
        context: ctx,
        builder: (dctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          titlePadding: const EdgeInsets.fromLTRB(22, 16, 10, 0),
          contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
          actionsPadding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  'Confirm Display Name',
                  style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(dctx).pop(false),
                icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.ink3),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Are you sure you want to update this display name?',
                  style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink2)),
              const SizedBox(height: 10),
              Text(value, style: AppText.poppins(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 10),
              Text('Please check the spelling and spacing, then click OK to confirm.',
                  style: AppText.poppins(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
            ],
          ),
          actions: [
            ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(dctx).pop(false)),
            ProtoButton('OK', small: true, onTap: () => Navigator.of(dctx).pop(true)),
          ],
        ),
      );

  /// The web's "Display Name Status": the current name and the requested one
  /// (or "No pending change"), each with its review status.
  Future<void> _showDisplayNameStatus() async {
    final auth = AppScope.of(context).auth;
    setState(() => _displayStatusLoading = true);
    DisplayNameRequest req;
    try {
      req = await auth.fetchDisplayNameStatus();
    } catch (e) {
      if (mounted) appToast(context, _errorText(e, 'Failed to fetch status.'), isError: true);
      return;
    } finally {
      if (mounted) setState(() => _displayStatusLoading = false);
    }
    if (!mounted) return;

    Widget row(String label, String value, String status, {bool muted = false}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink3)),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: AppText.sans(
                        size: 14.5,
                        weight: muted ? FontWeight.w500 : FontWeight.w700,
                        color: muted ? AppColors.ink3 : AppColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
              if (status.isNotEmpty) ...[const SizedBox(width: 10), _displayNamePill(status)],
            ],
          ),
        );

    final current = _displayName;
    await showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titlePadding: const EdgeInsets.fromLTRB(22, 16, 10, 0),
        contentPadding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
        title: Row(
          children: [
            Expanded(
              child: Text(
                'Display Name Status',
                style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
              ),
            ),
            IconButton(
              onPressed: () => Navigator.of(dctx).pop(),
              icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.ink3),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        content: Container(
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.line2),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              row(
                'Current display name',
                (current?.displayName.isNotEmpty ?? false) ? current!.displayName : '-',
                current?.nameStatus ?? '',
              ),
              const Divider(height: 1, color: AppColors.line2),
              req.isPending
                  ? row('Requested display name', req.newDisplayName, req.newNameStatus)
                  : row('Requested display name', 'No pending change', '', muted: true),
            ],
          ),
        ),
      ),
    );
  }

  void _editProfile() {
    final whatsAppAbout = TextEditingController(text: _profile?['about'] ?? _profile?['whatsAppAbout'] ?? '');
    final email = TextEditingController(text: _profile?['email'] ?? '');
    final desc = TextEditingController(text: _profile?['description'] ?? '');

    // Website cleanup: strip brackets if stored as a list string
    String initialWebsite = '';
    final rawWebsites = _profile?['websites'] ?? _profile?['website'];
    if (rawWebsites is List) {
      initialWebsite = rawWebsites.isNotEmpty ? rawWebsites.first.toString() : '';
    } else if (rawWebsites != null) {
      initialWebsite = rawWebsites.toString();
    }
    if (initialWebsite.startsWith('[') && initialWebsite.endsWith(']')) {
      initialWebsite = initialWebsite.substring(1, initialWebsite.length - 1).trim();
    }
    final website = TextEditingController(text: initialWebsite);

    final address = TextEditingController(text: _profile?['address'] ?? '');

    const verticalOptions = {
      'AUTO': 'Automotive',
      'BEAUTY': 'Beauty, Spa, and Salon',
      'APPAREL': 'Clothing',
      'EDU': 'Education',
      'ENTERTAIN': 'Entertainment',
      'EVENT_PLAN': 'Event Planning and Services',
      'FINANCE': 'Finance and Banking',
      'GROCERY': 'Food and Groceries',
      'GOVT': 'Public Service',
      'HOTEL': 'Hotel and Lodging',
      'HEALTH': 'Medical and Health',
      'NONPROFIT': 'Charity',
      'PROF_SERVICES': 'Professional Services',
      'RETAIL': 'Shopping and Retail',
      'TRAVEL': 'Travel and Transportation',
      'RESTAURANT': 'Restaurant',
      'NOT_A_BIZ': 'Not a Business',
      'UNDEFINED': 'Undefined',
      'OTHER': 'Other',
    };

    String selectedVertical = (_profile?['vertical'] ?? 'HOTEL').toString().toUpperCase();
    if (!verticalOptions.containsKey(selectedVertical)) {
      selectedVertical = 'OTHER';
    }

    String? tempLogoUrl = _profile?['profile_picture_url'] ?? _profile?['whatsAppDisplayImage'];
    bool uploadingLogo = false;
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        Widget field(String l, TextEditingController c, {int maxLines = 1, bool required = false, int? maxLen}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(TextSpan(
                style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
                children: [
                  TextSpan(text: l),
                  if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger)),
                ],
              )),
              const SizedBox(height: 6),
              TextField(
                controller: c,
                maxLines: maxLines,
                maxLength: maxLen,
                style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  counterText: '',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.line, width: 1.5),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                  ),
                ),
              ),
              if (maxLen != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: StatefulBuilder(
                      builder: (context, setFieldSt) {
                        c.addListener(() {
                          if (context.mounted) setFieldSt(() {});
                        });
                        return Text(
                          '${c.text.length} / $maxLen',
                          style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        );

        return StatefulBuilder(
          builder: (ctx, setSt) {
            return Container(
              height: MediaQuery.of(ctx).size.height * 0.88,
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ProtoSheetHandle(),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Edit Profile Details',
                          style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                        ),
                      ),
                      ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(ctx).pop()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(color: AppColors.line),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: () {
                                  if (uploadingLogo) {
                                    return const Center(
                                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreen)),
                                    );
                                  }
                                  if (tempLogoUrl != null && tempLogoUrl!.isNotEmpty) {
                                    return Image.network(
                                      tempLogoUrl!,
                                      width: 64,
                                      height: 64,
                                      fit: BoxFit.cover,
                                      errorBuilder: (context, error, stackTrace) =>
                                          const Padding(padding: EdgeInsets.all(12.0), child: EvaLogo(height: 40, onGreen: false)),
                                    );
                                  }
                                  return const Padding(padding: EdgeInsets.all(12.0), child: EvaLogo(height: 40, onGreen: false));
                                }(),
                              ),
                              const SizedBox(width: 16),
                              ElevatedButton.icon(
                                onPressed: uploadingLogo
                                    ? null
                                    : () async {
                                        try {
                                          final authRepo = AppScope.of(context).auth;
                                          final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90);
                                          if (picked == null) return;
                                          setSt(() => uploadingLogo = true);
                                          final bytes = await picked.readAsBytes();

                                          String? mime = picked.mimeType;
                                          if (mime == null) {
                                            final ext = picked.name.split('.').last.toLowerCase();
                                            if (ext == 'jpg' || ext == 'jpeg') {
                                              mime = 'image/jpeg';
                                            } else if (ext == 'png') {
                                              mime = 'image/png';
                                            } else if (ext == 'gif') {
                                              mime = 'image/gif';
                                            } else if (ext == 'webp') {
                                              mime = 'image/webp';
                                            }
                                          }

                                          final fileUrl = await authRepo.uploadProfilePicture(bytes, picked.name, contentType: mime);
                                          setSt(() {
                                            tempLogoUrl = fileUrl;
                                            uploadingLogo = false;
                                          });
                                          if (ctx.mounted) {
                                            appToast(ctx, 'Logo uploaded successfully', isSuccess: true);
                                          }
                                        } catch (e) {
                                          setSt(() => uploadingLogo = false);
                                          if (ctx.mounted) {
                                            appToast(ctx, 'Upload failed: $e', isError: true);
                                          }
                                        }
                                      },
                                icon: const Icon(Icons.upload_rounded, size: 16, color: AppColors.evaGreenDark),
                                label: Text(
                                  'Change Logo',
                                  style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDark),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: AppColors.evaGreenDark,
                                  elevation: 0,
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  shape: const StadiumBorder(side: BorderSide(color: AppColors.evaGreen, width: 1.5)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          field('WhatsApp About', whatsAppAbout, maxLen: 139, required: true),
                          field('Email', email, required: true),
                          field('Description', desc, maxLines: 3, maxLen: 512, required: true),
                          field('Website', website, required: false),

                          // Business Vertical
                          Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text.rich(TextSpan(
                                  style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
                                  children: const [
                                    TextSpan(text: 'Business Vertical'),
                                    TextSpan(text: ' *', style: TextStyle(color: AppColors.danger)),
                                  ],
                                )),
                                const SizedBox(height: 6),
                                DropdownButtonFormField<String>(
                                  initialValue: selectedVertical,
                                  items: verticalOptions.entries.map((e) {
                                    return DropdownMenuItem<String>(
                                      value: e.key,
                                      child: Text(
                                        e.value,
                                        style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    setSt(() {
                                      selectedVertical = val ?? selectedVertical;
                                    });
                                  },
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: const BorderSide(color: AppColors.line, width: 1.5),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                                    ),
                                  ),
                                  dropdownColor: AppColors.surface,
                                  icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.ink3),
                                ),
                              ],
                            ),
                          ),

                          field('Address', address, maxLines: 3, maxLen: 256, required: true),
                          const SizedBox(height: 12),

                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: ElevatedButton.icon(
                              onPressed: saving
                                  ? null
                                  : () async {
                                      final newWhatsAppAbout = whatsAppAbout.text.trim();
                                      final newEmail = email.text.trim();
                                      final newDesc = desc.text.trim();
                                      final newWebsite = website.text.trim();
                                      final newAddress = address.text.trim();

                                      if (newWhatsAppAbout.isEmpty || newEmail.isEmpty) {
                                        appToast(ctx, 'WhatsApp About and email are required', isError: true);
                                        return;
                                      }

                                      setSt(() => saving = true);
                                      try {
                                        final repo = AppScope.of(context).auth;
                                        final updated = await repo.updateProfile({
                                          'name': _profile?['name'] ?? _profile?['username'] ?? '',
                                          'email': newEmail,
                                          'description': newDesc,
                                          'websites': newWebsite,
                                          'vertical': selectedVertical,
                                          'address': newAddress,
                                          'whatsAppAbout': newWhatsAppAbout,
                                          'whatsAppDisplayImage': tempLogoUrl ?? '',
                                        });
                                        setState(() {
                                          _profile = updated;
                                        });
                                        if (ctx.mounted) Navigator.of(ctx).pop();
                                        _snack('Profile updated successfully');
                                      } catch (e) {
                                        _snack('Failed to update profile: $e');
                                        setSt(() => saving = false);
                                      }
                                    },
                              icon: saving ? const SizedBox.shrink() : const Icon(Icons.check_rounded, size: 18, color: Colors.white),
                              label: saving
                                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : Text(
                                      'Save Changes',
                                      style: AppText.sans(size: 14, weight: FontWeight.w800, color: Colors.white),
                                    ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.evaGreen,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: const StadiumBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ---------------- Team ----------------
  List<Widget> _teamPanel() {
    if (_teamLoading && (_team == null || _team!.isEmpty)) {
      return [
        // Member count and Add Member button, then member cards.
        const SkeletonView(
          children: [
            Row(children: [SkeletonBox(width: 90, height: 14), Spacer(), SkeletonBox(width: 116, height: 36, radius: 10)]),
            SizedBox(height: 14),
            SkeletonCards(count: 4, lines: 1, chips: false, padding: EdgeInsets.zero),
          ],
        ),
      ];
    }

    return [
      Row(
        children: [
          ProtoPill('${team.length} members', pal: (AppColors.evaGreen50, AppColors.evaGreenDark)),
          const Spacer(),
          ProtoButton('Add Member', icon: Icons.person_add_alt_1_outlined, small: true, onTap: () => _memberForm()),
        ],
      ),
      const SizedBox(height: 12),
      if (team.isEmpty)
        const ProtoEmptyState(icon: Icons.people_outline_rounded, title: 'No team members added yet.', subtitle: 'Click "Add Member" to get started.')
      else
        ...team.map(_memberCard),
    ];
  }

  /// `.ibtn`: 36px round, transparent.
  Widget _actionBtn(IconData icon, VoidCallback onTap, {bool danger = false}) {
    return SizedBox(
      width: 36,
      height: 36,
      child: IconButton(
        onPressed: onTap,
        padding: EdgeInsets.zero,
        splashRadius: 18,
        icon: Icon(icon, size: 16, color: danger ? AppColors.danger : AppColors.ink3),
      ),
    );
  }

  Widget _memberCard(_Member a) {
    final words = a.name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final ini = words.isEmpty ? a.initial : (words[0][0] + (words.length > 1 ? words[1][0] : '')).toUpperCase();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: _cardDeco(),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
            child: Text(
              ini,
              style: AppText.display(size: 15, weight: FontWeight.w600, color: AppColors.ink),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink),
                ),
                const SizedBox(height: 3),
                Text('+${a.countryCode} ${a.mobile}', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
                const SizedBox(height: 3),
                ProtoPill(a.role, pal: ProtoPal.blue),
              ],
            ),
          ),
          _actionBtn(Icons.edit_outlined, () => _memberForm(existing: a)),
          _actionBtn(Icons.delete_outline_rounded, () => _deleteMember(a), danger: true),
        ],
      ),
    );
  }

  void _deleteMember(_Member a) {
    final authRepo = AppScope.of(context).auth;
    // Same wording and buttons as the web's Delete Member confirm.
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titlePadding: const EdgeInsets.fromLTRB(22, 16, 10, 0),
        contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
        actionsPadding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
        title: Row(
          children: [
            Expanded(
              child: Text(
                'Delete Member',
                style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
              ),
            ),
            IconButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.ink3),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        content: Text.rich(
          TextSpan(
            style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink2),
            children: [
              const TextSpan(text: 'Are you sure you want to delete '),
              TextSpan(
                text: a.name,
                style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
              ),
              const TextSpan(text: '?'),
            ],
          ),
        ),
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop(false)),
          ProtoButton.danger('Delete', small: true, onTap: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    ).then((ok) async {
      if (ok == true) {
        try {
          await authRepo.deleteTeamMember(a.id);
          _loadTeam();
          _snack('${a.name} deleted');
        } catch (e) {
          _snack('Failed to delete member: $e');
        }
      }
    });
  }

  void _showCountryCodePicker(BuildContext context, String currentSelected, ValueChanged<String> onSelected) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        String searchQuery = '';
        return StatefulBuilder(
          builder: (ctx, setSt) {
            final filtered = _countryCodesList.where((c) {
              final name = c['name'].toString().toLowerCase();
              final code = c['code'].toString().toLowerCase();
              final q = searchQuery.toLowerCase().replaceAll('+', '').trim();
              return name.contains(q) || code.contains(q);
            }).toList();

            return Container(
              height: MediaQuery.of(ctx).size.height * 0.70,
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 5,
                      decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Select Country Code',
                        style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                      ),
                      ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(ctx).pop()),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    onChanged: (val) {
                      setSt(() => searchQuery = val);
                    },
                    style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                    decoration: InputDecoration(
                      hintText: 'Search country or code...',
                      hintStyle: AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink4),
                      prefixIcon: const Icon(Icons.search, color: AppColors.ink3),
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.line, width: 1.5),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No countries found',
                              style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink4),
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (context, idx) {
                              final c = filtered[idx];
                              final code = c['code'].toString();
                              final isSel = code == currentSelected;
                              return Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(color: isSel ? AppColors.evaGreen50 : Colors.transparent, borderRadius: BorderRadius.circular(12)),
                                child: Material(
                                  color: Colors.transparent,
                                  child: ListTile(
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    title: Text(
                                      c['label'].toString(),
                                      style: AppText.poppins(
                                        size: 14,
                                        weight: isSel ? FontWeight.w700 : FontWeight.w600,
                                        color: isSel ? AppColors.evaGreenDeep : AppColors.ink,
                                      ),
                                    ),
                                    trailing: isSel ? const Icon(Icons.check_circle_rounded, color: AppColors.evaGreenDeep) : null,
                                    onTap: () {
                                      onSelected(code);
                                      Navigator.of(ctx).pop();
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _memberForm({_Member? existing}) {
    final name = TextEditingController(text: existing?.name ?? '');
    final mobile = TextEditingController(text: existing?.mobile ?? '');
    final role = TextEditingController(text: existing?.role ?? '');

    String selectedCc = existing?.countryCode ?? '91';
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          // Every member field is required, so each label carries a red *.
          Widget label(String text) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: text),
                TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.danger)),
              ]),
              style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
            ),
          );

          Widget field(String labelText, TextEditingController controller, String hint) => Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(labelText),
                TextField(
                  controller: controller,
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink4),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.line, width: 1.5),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
              ],
            ),
          );

          Widget countryCodeTriggerField(String labelText, String selectedValue, VoidCallback onTap) {
            final matchingCountry = _countryCodesList.firstWhere(
              (c) => c['code'].toString() == selectedValue,
              orElse: () => <String, dynamic>{'label': '+$selectedValue'},
            );
            final labelTextStr = matchingCountry['label'].toString();

            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(labelText),
                  InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 1.5)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            labelTextStr,
                            style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                          ),
                          const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.ink3),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 5,
                      decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        existing != null ? 'Edit Member' : 'Add Member',
                        style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                      ),
                      ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(ctx).pop()),
                    ],
                  ),
                  const SizedBox(height: 16),
                  field('Name', name, 'Full name'),
                  countryCodeTriggerField('Country Code', selectedCc, () {
                    _showCountryCodePicker(ctx, selectedCc, (val) {
                      setSt(() => selectedCc = val);
                    });
                  }),
                  field('Mobile Number', mobile, 'Enter mobile number'),
                  field('Role', role, 'e.g. Agent'),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final authRepo = AppScope.of(context).auth;
                              final inputName = name.text.trim();
                              final inputMobile = mobile.text.trim();
                              final inputRole = role.text.trim();

                              if (inputName.isEmpty) {
                                appToast(ctx, 'Please enter member name', isError: true);
                                return;
                              }
                              if (inputRole.isEmpty) {
                                appToast(ctx, 'Please enter member role', isError: true);
                                return;
                              }
                              if (inputRole.length < 2) {
                                appToast(ctx, 'Role must be at least 2 characters', isError: true);
                                return;
                              }

                              final trimmedMobile = inputMobile.replaceAll(RegExp(r'\s+'), '');
                              if (RegExp(r'[a-zA-Z]').hasMatch(trimmedMobile)) {
                                appToast(ctx, 'Only numbers allowed in Mobile Number', isError: true);
                                return;
                              }

                              final rawMobile = trimmedMobile.replaceAll(RegExp(r'\D'), '');
                              if (rawMobile.isEmpty) {
                                appToast(ctx, 'Please enter mobile number', isError: true);
                                return;
                              }

                              final ccInt = int.tryParse(selectedCc) ?? 91;
                              final reqLen = _countryLengths[ccInt] ?? 10;

                              if (rawMobile.length != reqLen) {
                                final cName = _countryNames[ccInt] ?? 'Selected country';
                                appToast(ctx, 'Mobile number for $cName (+$selectedCc) must be $reqLen digits', isError: true);
                                return;
                              }

                              setSt(() => saving = true);
                              try {
                                final payload = {
                                  'name': inputName,
                                  'role': inputRole,
                                  'countryCode': selectedCc,
                                  'mobile': rawMobile,
                                  'fullNumber': '$selectedCc$rawMobile',
                                };

                                if (existing != null) {
                                  await authRepo.updateTeamMember(existing.id, payload);
                                } else {
                                  await authRepo.addTeamMember(payload);
                                }

                                _loadTeam();
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                _snack(existing != null ? 'Member updated successfully' : 'Member added successfully');
                              } catch (e) {
                                if (ctx.mounted) {
                                  appToast(ctx, 'Error saving member: $e', isError: true);
                                }
                                setSt(() => saving = false);
                              }
                            },
                      icon: saving ? const SizedBox.shrink() : const Icon(Icons.check_rounded, size: 18, color: Colors.white),
                      label: saving
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Text(
                              existing != null ? 'Save Changes' : 'Add Member',
                              style: AppText.poppins(size: 15, weight: FontWeight.w800, color: Colors.white),
                            ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.evaGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------------- Password ----------------
  List<Widget> _passwordPanel() => [const _PasswordPanel()];

  // ---------------- Pricing (per-country WhatsApp conversation rates) ----------------
  void _selectCountrySheet() {
    if (_countries == null || _countries!.isEmpty) return;
    final searchController = TextEditingController();
    List<Map<String, dynamic>> filtered = List.from(_countries!);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          return Container(
            height: MediaQuery.of(ctx).size.height * 0.75,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 16),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Select Country',
                      style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                    ),
                    ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(ctx).pop()),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: searchController,
                  onChanged: (val) {
                    setSt(() {
                      filtered = _countries!.where((c) => (c['name'] ?? '').toString().toLowerCase().contains(val.toLowerCase())).toList();
                    });
                  },
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: 'Search',
                    hintStyle: AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink4),
                    prefixIcon: const Icon(Icons.search, size: 20, color: AppColors.ink3),
                    filled: true,
                    fillColor: AppColors.surface2,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (ctx, index) {
                      final item = filtered[index];
                      final isSelected = _selectedCountry?['_id'] == item['_id'];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(color: isSelected ? AppColors.evaGreen50 : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                        child: Material(
                          color: Colors.transparent,
                          child: ListTile(
                            onTap: () {
                              setState(() => _selectedCountry = item);
                              Navigator.of(ctx).pop();
                            },
                            title: Text(
                              (item['name'] ?? '').toString(),
                              style: AppText.poppins(
                                size: 14.5,
                                weight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                color: isSelected ? AppColors.evaGreenDeep : AppColors.ink,
                              ),
                            ),
                            trailing: isSelected ? const Icon(Icons.check_rounded, color: AppColors.evaGreenDeep) : null,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _pricingPanel(AppNav nav) {
    if (_countriesLoading && _countries == null) {
      return [
        // The pricing card: title, country picker, service area and four price tiles.
        const SkeletonView(
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [SkeletonBox.circle(34), SizedBox(width: 12), SkeletonBox(width: 170, height: 15)]),
                  SizedBox(height: 16),
                  SkeletonBox(height: 50, radius: 12),
                  SizedBox(height: 14),
                  Align(alignment: Alignment.centerLeft, child: SkeletonBox(width: 190, height: 12)),
                  SizedBox(height: 14),
                  SkeletonStats(count: 4, padding: EdgeInsets.zero),
                ],
              ),
            ),
          ],
        ),
      ];
    }

    final String activeCountryName = (_selectedCountry?['name'] ?? 'Select Country').toString();
    final bool isIndia = activeCountryName.toLowerCase() == 'india';

    final dynamic authCost = _selectedCountry?['authentication'] ?? 0.0;
    final dynamic marketingCost = _selectedCountry?['marketing'] ?? 0.0;
    final dynamic utilityCost = _selectedCountry?['utility'] ?? 0.0;
    final dynamic serviceCost = _selectedCountry?['service'] ?? 0.0;

    Widget pricingCard(String label, dynamic val, IconData icon, (Color, Color) pal) {
      final raw = val.toString();
      final shown = num.tryParse(raw) != null ? '₹$raw' : raw;
      return Expanded(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: _cardDeco(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProtoTile(icon, size: 36, pal: pal),
              const SizedBox(height: 8),
              Text(label, style: ProtoText.t3()),
              const SizedBox(height: 8),
              Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.num(shown.length > 9 ? 17 : 23)),
              const SizedBox(height: 8),
              Text('per conversation', style: ProtoText.t3()),
            ],
          ),
        ),
      );
    }

    return [
      _pCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Conversation Pricing',
              style: AppText.display(size: 17, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
            ),
            const SizedBox(height: 10),
            GestureDetector(
              onTap: _selectCountrySheet,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.line),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.public_rounded, size: 14, color: AppColors.ink2),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        activeCountryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: AppColors.ink2),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text('Service Area: $activeCountryName ${isIndia ? '( Home Town )' : ''}', style: ProtoText.t3()),
          ],
        ),
      ),
      const SizedBox(height: 12),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            pricingCard('Authentication', authCost, Icons.shield_outlined, ProtoPal.blue),
            const SizedBox(width: 12),
            pricingCard('Marketing', marketingCost, Icons.flag_outlined, ProtoPal.purple),
          ],
        ),
      ),
      const SizedBox(height: 12),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            pricingCard('Utility', utilityCost, Icons.bolt_rounded, ProtoPal.amber),
            const SizedBox(width: 12),
            pricingCard('Session', serviceCost, Icons.chat_bubble_outline_rounded, ProtoPal.green),
          ],
        ),
      ),
    ];
  }

  // ---------------- Subscription ----------------
  List<Widget> _subscriptionPanel() {
    final p = _plan;
    final rawName = p?.name ?? 'ecommerce';
    final planName = rawName.isEmpty ? 'Plan' : '${rawName[0].toUpperCase()}${rawName.substring(1)}';
    final unlimited = p?.isUnlimited ?? false;
    final start = DateTime.tryParse(p?.startDate ?? '');
    final startStr = start != null ? _fmtDate(start) : '—';

    String endStr, durationStr;
    if (p == null) {
      endStr = durationStr = '—';
    } else if (unlimited) {
      endStr = durationStr = 'Unlimited';
    } else {
      final v = p.validity ?? '';
      DateTime? end;
      if (v.contains('-')) {
        end = DateTime.tryParse(v);
      } else if (start != null && int.tryParse(v) != null) {
        end = DateTime(start.year, start.month + int.parse(v), start.day);
      }
      endStr = end != null ? _fmtDate(end) : '—';
      if (end != null && start != null) {
        final days = end.difference(start).inDays;
        final months = (days / 30.4).round();
        if (months >= 12 && months % 12 == 0) {
          final yrs = months ~/ 12;
          durationStr = '$yrs ${yrs == 1 ? 'year' : 'years'}';
        } else if (months > 0) {
          durationStr = '$months ${months == 1 ? 'month' : 'months'}';
        } else {
          durationStr = '$days ${days == 1 ? 'day' : 'days'}';
        }
      } else {
        durationStr = '—';
      }
    }

    final priceVal = (p?.hasPlan ?? false) ? planPriceValue(rawName, p!.validity ?? '', p.startDate ?? '') : 0;
    final priceStr = priceVal > 0 ? inr(priceVal) : '—';

    final sess = AppScope.of(context).session;
    final valStr = (p?.validity ?? '').toLowerCase();
    final isEcommercePlan = rawName.toLowerCase().contains('ecommerce') || rawName.toLowerCase() == 'ecommerce' || sess.planName.contains('ecommerce');
    final isUnlimitedPlan = unlimited || valStr.contains('unlimited') || rawName.toLowerCase().contains('unlimited');
    final isEcommerceUnlimited = isEcommercePlan || sess.isEcommerceUnlimited;
    final isLowerUnlimited = isUnlimitedPlan && !isEcommercePlan;

    const shadow = GlassIconButton.onGreenShadow;
    final white = Colors.white;
    return [
      // `.gcard`: the current plan on the green gradient.
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: AppColors.evaGradient,
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [BoxShadow(color: Color(0x4056C221), blurRadius: 24, offset: Offset(0, 10))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Current Plan',
                    style: AppText.sans(size: 11.5, weight: FontWeight.w700, color: white.withValues(alpha: 0.85)).copyWith(shadows: shadow),
                  ),
                ),
                _glassPill('● Active'),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              planName,
              style: AppText.display(size: 25, weight: FontWeight.w700, letterSpacing: -0.4, color: white).copyWith(shadows: shadow),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _planFact('Started On', startStr)),
                const SizedBox(width: 8),
                Expanded(child: _planFact('End Date', endStr)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _planFact('Duration', durationStr)),
                const SizedBox(width: 8),
                Expanded(child: _planFact('Price', priceStr)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              isEcommerceUnlimited
                  ? 'Unlimited Ecommerce plan — no renewal needed'
                  : (isLowerUnlimited ? 'Unlimited $planName plan — Upgrade to Ecommerce available' : (endStr != '—' ? 'Next billing on $endStr' : ' ')),
              style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: white.withValues(alpha: 0.85)).copyWith(shadows: shadow),
            ),
            if (!isEcommerceUnlimited) ...[
              // shown on iOS too: see kInAppPayments
              const SizedBox(height: 10),
              Material(
                color: Colors.white,
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () async {
                    await showRenewPlanSheet(context, planName: isLowerUnlimited ? 'ecommerce' : rawName);
                    if (mounted) _handleRefresh();
                  },
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.refresh_rounded, size: 18, color: AppColors.evaGreenDark),
                        const SizedBox(width: 8),
                        Text(
                          isLowerUnlimited ? 'Upgrade to Ecommerce Plan' : 'Renew Now',
                          style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.evaGreenDark),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (kInAppPayments) ...[
              Expanded(child: _linkCard(Icons.layers_outlined, 'Check other plans', 'Compare & upgrade', ProtoPal.green, _compare)),
              const SizedBox(width: 12),
            ],
            Expanded(child: _linkCard(Icons.receipt_long_outlined, 'Billing', 'Invoices & history', ProtoPal.blue, _billingHistory)),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Text('Plan details are loaded live from your billing account.', textAlign: TextAlign.center, style: ProtoText.t3()),
    ];
  }

  /// A tappable card with a tinted tile, a title and a hint.
  Widget _linkCard(IconData icon, String title, String sub, (Color, Color) pal, VoidCallback onTap) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFE9EFE6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProtoTile(icon, size: 38, pal: pal),
              const SizedBox(height: 8),
              Text(
                title,
                style: AppText.sans(size: 14.5, weight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 8),
              Text(sub, style: ProtoText.t3()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _glassPill(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: Colors.white),
    ),
  );

  Widget _planFact(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: AppText.sans(size: 10.5, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.75)).copyWith(shadows: GlassIconButton.onGreenShadow),
      ),
      const SizedBox(height: 2),
      Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.sans(size: 13.5, weight: FontWeight.w800, color: Colors.white).copyWith(shadows: GlassIconButton.onGreenShadow),
      ),
    ],
  );

  void _compare() async {
    final p = _plan;
    await showPlansSheet(
      context,
      currentPlan: p?.name ?? 'ecommerce',
      validity: p?.validity ?? '',
      startDate: p?.startDate ?? '',
      toast: _snack,
      isRenewal: true,
    );
    if (mounted) _handleRefresh();
  }

  void _billingHistory() {
    // Real paid invoices from the plan history (records carrying an amount /
    // invoice number), newest first.
    final all = _plan?.history ?? const [];
    final records = all.where((r) => (r.amount ?? 0) > 0 || (r.invoiceNumber ?? '').isNotEmpty).toList().reversed.toList();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).padding.bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 5,
                decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Billing History',
              style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
            ),
            const SizedBox(height: 12),
            if (records.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'No billing records yet.',
                    style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: records.length,
                  itemBuilder: (_, i) {
                    final r = records[i];
                    final name = r.name.isEmpty ? 'Plan' : '${r.name[0].toUpperCase()}${r.name.substring(1)}';
                    final d = DateTime.tryParse(r.startDate);
                    final dateStr = d != null ? _fmtDate(d) : r.startDate;
                    final sub = [
                      r.status,
                      if ((r.invoiceNumber ?? '').isNotEmpty) r.invoiceNumber,
                      dateStr,
                    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
                      child: Row(
                        children: [
                          const ProtoTile(Icons.receipt_long_outlined, size: 40, pal: ProtoPal.blue),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$name Plan',
                                  style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  sub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            r.amount != null ? inr(r.amount!) : '—',
                            style: AppText.display(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------- Transactions (live invoices) ----------------
  String _fmtTxnDate(dynamic raw) {
    if (raw == null) return '';
    DateTime? dt;
    if (raw is num) {
      dt = DateTime.fromMillisecondsSinceEpoch(raw.toInt() < 10000000000 ? raw.toInt() * 1000 : raw.toInt());
    } else {
      final str = raw.toString().trim();
      final parsed = int.tryParse(str);
      if (parsed != null) {
        dt = DateTime.fromMillisecondsSinceEpoch(parsed < 10000000000 ? parsed * 1000 : parsed);
      } else {
        dt = DateTime.tryParse(str);
      }
    }
    if (dt == null) return raw.toString();

    final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hour = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final sec = dt.second.toString().padLeft(2, '0');
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $hour:$min:$sec';
  }

  /// Builds the transaction's invoice PDF the way my.askeva.io does (the
  /// AskEVA template filled with the invoice no., date, amounts and the
  /// account's name/address/PIN from /userattr) and saves it with the
  /// system save dialog. Like the web, only paid (success/approved)
  /// transactions with an invoice id have an invoice.
  Future<void> _downloadInvoice(Map<String, dynamic> txn, String? invoiceId) async {
    final status = (txn['status'] ?? '').toString().trim().toLowerCase();
    if (invoiceId == null ||
        invoiceId.trim().isEmpty ||
        invoiceId.trim().toLowerCase() == 'no data' ||
        invoiceId.trim().toLowerCase() == 'null' ||
        !const {'success', 'approved', 'paid'}.contains(status)) {
      _snack('No invoice available for this transaction');
      return;
    }
    final svc = AppScope.of(context);
    try {
      final template = (await rootBundle.load(kWalletInvoiceTemplateAsset)).buffer.asUint8List();
      var account = _userAttr;
      if (account == null) {
        try {
          account = await svc.auth.fetchUserAttr();
        } catch (_) {}
      }
      final bytes = buildWalletInvoicePdf(template: template, invoiceId: invoiceId, txn: txn, account: account);
      if (!mounted) return;
      await saveExportFile(context: context, filename: walletInvoiceFileName(invoiceId), fileBytes: bytes, savedLabel: 'Invoice saved');
    } catch (e) {
      debugPrint('Invoice download failed: $e');
      if (mounted) appToast(context, 'Failed to download invoice', isError: true);
    }
  }

  List<Widget> _transactionsPanel() {
    return [
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _invoices,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const SkeletonCards(count: 5, lines: 0, chips: false, padding: EdgeInsets.zero);
          }
          if (snap.hasError) {
            return Padding(
              padding: const EdgeInsets.only(top: 30),
              child: Center(
                child: Text(snap.error.toString().replaceFirst('Exception: ', ''), textAlign: TextAlign.center, style: AppText.caption),
              ),
            );
          }
          final txns = snap.data ?? const [];
          if (txns.isEmpty) {
            return const ProtoEmptyState(icon: Icons.receipt_long_outlined, title: 'No transactions yet');
          }

          final int totalItems = txns.length;
          final int totalPages = (totalItems / _txnPageSize).ceil();
          if (_txnPage > totalPages) {
            _txnPage = totalPages > 0 ? totalPages : 1;
          }

          final int startIdx = (_txnPage - 1) * _txnPageSize;
          final int endIdx = (startIdx + _txnPageSize) > totalItems ? totalItems : (startIdx + _txnPageSize);
          final paginatedTxns = txns.sublist(startIdx, endIdx);

          return Column(
            children: [
              for (final t in paginatedTxns) _invoiceCard(t),
              if (totalPages > 1) ...[
                const SizedBox(height: 6),
                // `.pager`: "Page x of n", then ‹ 1 2 3 ›.
                Row(
                  children: [
                    Text('Page $_txnPage of $totalPages', style: ProtoText.t3()),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        reverse: true,
                        child: Row(
                          children: [
                            SizedBox(
                              width: 36,
                              height: 36,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                tooltip: 'Previous page',
                                onPressed: _txnPage > 1 ? () => setState(() => _txnPage--) : null,
                                icon: Icon(Icons.chevron_left_rounded, size: 18, color: _txnPage > 1 ? AppColors.ink3 : AppColors.ink4.withValues(alpha: 0.5)),
                              ),
                            ),
                            for (int p = 1; p <= totalPages; p++) ...[
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: () => setState(() => _txnPage = p),
                                child: Container(
                                  constraints: const BoxConstraints(minWidth: 32),
                                  height: 32,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _txnPage == p ? AppColors.ink : Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: _txnPage == p ? AppColors.ink : AppColors.line),
                                  ),
                                  child: Text(
                                    p.toString(),
                                    style: AppText.sans(size: 12, weight: FontWeight.w800, color: _txnPage == p ? Colors.white : AppColors.ink),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                            SizedBox(
                              width: 36,
                              height: 36,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                tooltip: 'Next page',
                                onPressed: _txnPage < totalPages ? () => setState(() => _txnPage++) : null,
                                icon: Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: _txnPage < totalPages ? AppColors.ink3 : AppColors.ink4.withValues(alpha: 0.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    ];
  }

  String _resolveTxnReason(Map<String, dynamic> t, bool isDeducted) {
    bool isGeneric(dynamic raw) {
      if (raw == null) return true;
      final s = raw.toString().trim().toLowerCase();
      if (s.isEmpty) return true;
      // Broad match (not just exact) — backend values seen in the wild
      // include variants like "No Data", "No Data Available", "No data
      // found", "No Data.", which an exact-equality check misses.
      if (s.contains('no data') || s.replaceAll(RegExp(r'[\s_-]'), '') == 'nodata') return true;
      return s == 'n/a' ||
          s == 'na' ||
          s == 'none' ||
          s == 'null' ||
          s == 'undefined' ||
          s == '-' ||
          s == '—' ||
          s == 'success' ||
          s == 'approved' ||
          s == 'paid' ||
          s == 'pending' ||
          s == 'deducted' ||
          s == 'completed' ||
          s == 'failed' ||
          s == 'rejected';
    }

    // Check candidate fields for a meaningful description
    final candidates = [
      t['reason'],
      t['description'],
      t['remarks'],
      t['title'],
      t['note'],
      t['notes'],
      t['comment'],
      t['planName'],
      t['packageName'],
      t['paymentType'],
      t['type'],
    ];

    for (final c in candidates) {
      if (!isGeneric(c)) {
        final str = c.toString().trim();
        if (str.isNotEmpty) return str;
      }
    }

    return isDeducted ? 'Wallet Deduction' : 'Wallet Recharge';
  }

  Widget _invoiceCard(Map<String, dynamic> t) {
    final String id = (t['_id'] ?? '').toString();
    final String rawDate = (t['createdAt'] ?? '').toString();
    final String dateStr = _fmtTxnDate(rawDate);

    final double totalAmount = double.tryParse((t['totalAmountPaid'] ?? '').toString()) ?? 0.0;
    final double deductedAmount = double.tryParse((t['deductedAmount'] ?? '').toString()) ?? 0.0;
    final String statusVal = (t['status'] ?? '').toString();

    String label = statusVal;
    Color statusColor = AppColors.ink3;
    final bool isDeducted = deductedAmount > 0 || statusVal.toLowerCase() == 'deducted';

    if (isDeducted) {
      label = 'Deducted';
      statusColor = const Color(0xFFFF6A13);
    } else {
      switch (statusVal.toLowerCase()) {
        case 'approved':
        case 'success':
        case 'paid':
          label = 'Paid';
          statusColor = AppColors.evaGreenDeep;
          break;
        case 'pending':
          label = 'Pending';
          statusColor = const Color(0xFFFAAD14);
          break;
        case 'rejected':
        case 'failed':
          label = 'Rejected';
          statusColor = AppColors.danger;
          break;
        default:
          label = statusVal.isNotEmpty ? statusVal : 'Paid';
          statusColor = AppColors.evaGreenDeep;
          break;
      }
    }

    final String reason = _resolveTxnReason(t, isDeducted);
    final double displayAmount = isDeducted ? deductedAmount : totalAmount;
    final String rawInvoiceId = (t['invoice_id'] ?? '').toString().trim();
    final String invoiceId = (rawInvoiceId.toLowerCase() == 'no data' || rawInvoiceId.toLowerCase() == 'null') ? '' : rawInvoiceId;
    final bool isExpanded = _expandedTxns.contains(id);

    final double prevBal = double.tryParse((t['balance'] ?? '').toString()) ?? 0.0;
    final double currBal = double.tryParse((t['currentBalance'] ?? '').toString()) ?? 0.0;

    String sanitizeVal(dynamic val, [String fallback = 'N/A']) {
      if (val == null) return fallback;
      final str = val.toString().trim();
      final low = str.toLowerCase();
      if (low.isEmpty || low == 'no data' || low == 'no-data' || low == 'no_data' || low == 'nodata' || low == 'null' || low == 'undefined' || low == 'none') {
        return fallback;
      }
      return str;
    }

    final String accountNo = sanitizeVal(t['accountNumber'], 'N/A');
    final String payerName = sanitizeVal(t['payerName'], 'Askeva API');
    final String payMethod = sanitizeVal(t['paymentMethod'], isDeducted ? 'Wallet' : 'Online');
    final double gstAmount = double.tryParse((t['gstAmount'] ?? '').toString()) ?? 0.0;
    final double gateCharges = double.tryParse((t['paymentGateway'] ?? '').toString()) ?? 0.0;

    Widget detailRow(String k, String v, {bool last = false}) => Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            k,
            style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              softWrap: true,
              style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );

    Widget gridBox(String label, String value) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: ProtoText.t3()),
            const SizedBox(height: 2),
            Text(
              value,
              style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
            ),
          ],
        ),
      ),
    );

    // The status pill's colour pair, from the status colour above.
    final pal = statusColor == AppColors.danger
        ? ProtoPal.red
        : statusColor == const Color(0xFFFAAD14)
        ? ProtoPal.amber
        : statusColor == const Color(0xFFFF6A13)
        ? ProtoPal.orange
        : ProtoPal.green;
    void toggle() {
      setState(() {
        if (isExpanded) {
          _expandedTxns.remove(id);
        } else {
          _expandedTxns.add(id);
        }
      });
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: _cardDeco(),
      child: Column(
        children: [
          GestureDetector(
            onTap: toggle,
            behavior: HitTestBehavior.opaque,
            child: Row(
              children: [
                Material(
                  color: AppColors.surface3,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _downloadInvoice(t, invoiceId),
                    child: const SizedBox(width: 36, height: 36, child: Icon(Icons.download_rounded, size: 16, color: AppColors.ink2)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        reason,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(dateStr, style: ProtoText.t3()),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('₹${displayAmount.toStringAsFixed(2)}', style: ProtoText.num(14, color: isDeducted ? const Color(0xFFC2410C) : AppColors.evaGreen)),
                    const SizedBox(height: 4),
                    ProtoPill(label, pal: pal),
                  ],
                ),
                const SizedBox(width: 4),
                Icon(isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
              ],
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(color: AppColors.line, height: 1),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      gridBox('Previous Balance', '₹${prevBal.toStringAsFixed(2)}'),
                      const SizedBox(width: 10),
                      gridBox('Current Balance', '₹${currBal.toStringAsFixed(2)}'),
                    ],
                  ),
                  const SizedBox(height: 4),
                  detailRow('Description', reason),
                  detailRow('Date', dateStr),
                  detailRow('Status', label),
                  detailRow('Account No', accountNo),
                  detailRow('Payer Name', payerName),
                  detailRow('Amount Deducted', isDeducted ? deductedAmount.toStringAsFixed(2) : '—'),
                  detailRow('Recharge Amount', !isDeducted ? totalAmount.toStringAsFixed(2) : '—'),
                  detailRow('GST', gstAmount > 0 ? gstAmount.toStringAsFixed(2) : 'N/A'),
                  detailRow('Payment Gateway', gateCharges.toStringAsFixed(2)),
                  detailRow('Payment Method', payMethod),
                  detailRow('Grand Total', '₹${displayAmount.toStringAsFixed(2)}', last: true),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PasswordPanel extends StatefulWidget {
  const _PasswordPanel();
  @override
  State<_PasswordPanel> createState() => _PasswordPanelState();
}

class _PasswordPanelState extends State<_PasswordPanel> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _showOld = false, _showNew = false, _showConf = false;
  bool _saving = false;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _snack(String m, {bool isError = false}) {
    if (mounted) appToast(context, m, isError: isError);
  }

  Future<void> _save() async {
    final oldPass = _old.text;
    final newPass = _new.text;
    final confirmPass = _confirm.text;

    if (oldPass.isEmpty || newPass.isEmpty || confirmPass.isEmpty) {
      _snack('All password fields are required', isError: true);
      return;
    }
    if (newPass.length < 8) {
      _snack('Password must be at least 8 characters!', isError: true);
      return;
    }
    if (newPass != confirmPass) {
      _snack('Passwords do not match!', isError: true);
      return;
    }
    if (oldPass == newPass) {
      _snack('Password already exists, provide new password!', isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final authRepo = AppScope.of(context).auth;
      await authRepo.changePassword(oldPass, newPass, confirmPass);
      _snack('Password changed successfully');
      _old.clear();
      _new.clear();
      _confirm.clear();
    } catch (e) {
      _snack('Password cannot be changed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// A required field's label with a red * (all three password fields are required).
  Widget labelWithStar(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text.rich(
      TextSpan(children: [
        TextSpan(text: text),
        TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.danger)),
      ]),
      style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
    ),
  );

  /// `.field` with `.pwrap`: label, a 48px input and the eye button.
  Widget _field(String label, TextEditingController c, bool show, VoidCallback toggle, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        labelWithStar(label),
        TextField(
          controller: c,
          obscureText: !show,
          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            suffixIcon: IconButton(
              onPressed: toggle,
              splashRadius: 18,
              icon: Icon(show ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18, color: AppColors.ink3),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: AppColors.line, width: 1.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ProtoTile(Icons.lock_outline_rounded, size: 44),
          const SizedBox(height: 10),
          Text(
            'Change Password',
            style: AppText.display(size: 17, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
          ),
          const SizedBox(height: 10),
          Text('Use at least 8 characters with a mix of letters, numbers & symbols.', style: ProtoText.t3()),
          const SizedBox(height: 10),
          _field('Old Password', _old, _showOld, () => setState(() => _showOld = !_showOld), 'Old Password'),
          const SizedBox(height: 10),
          _field('New Password', _new, _showNew, () => setState(() => _showNew = !_showNew), 'New Password'),
          const SizedBox(height: 10),
          _field('Retype New Password', _confirm, _showConf, () => setState(() => _showConf = !_showConf), 'Retype New Password'),
          const SizedBox(height: 10),
          ProtoButton(_saving ? 'Saving…' : 'Save Changes', icon: Icons.check_rounded, block: true, busy: _saving, onTap: _saving ? null : _save),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New-UI pieces (prototype `.card`, `.pflogo`).
// ---------------------------------------------------------------------------

/// `.card`: white, r20, hairline, faint shadow.
BoxDecoration _cardDeco({Color color = Colors.white, Color border = const Color(0xFFE9EFE6)}) => BoxDecoration(
  color: color,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: border),
  boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
);

/// `.pflogo`: the business logo — the uploaded picture, else lime initials
/// on the brand gradient (else the EVA mark).
class _ProfileLogo extends StatelessWidget {
  final double size;
  final String? imageUrl;
  final String initials;
  const _ProfileLogo({required this.size, required this.imageUrl, required this.initials});

  @override
  Widget build(BuildContext context) {
    final fallback = initials.isNotEmpty
        ? Text(
            initials,
            style: AppText.display(size: size * 0.35, weight: FontWeight.w700, color: AppColors.evaLimeGlow),
          )
        : Padding(
            padding: EdgeInsets.all(size * 0.18),
            child: EvaMark(size: size * 0.64),
          );
    final url = imageUrl ?? '';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: AppColors.evaGradient,
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: const [BoxShadow(color: Color(0x40123F15), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: url.isNotEmpty ? ProfilePhoto(url: url, width: size, height: size, fallback: fallback) : fallback,
    );
  }
}
