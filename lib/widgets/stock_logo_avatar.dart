import 'package:flutter/material.dart';
import '../data/nse_directory.dart';

class StockLogoAvatar extends StatelessWidget {
  final String symbol;
  final String? isin;
  final double size;
  final double fontSize;

  const StockLogoAvatar({
    super.key,
    required this.symbol,
    this.isin,
    this.size = 40,
    this.fontSize = 13.5,
  });

  static final Map<String, String> _directoryIsinMap = {
    for (final s in kAllNseStocks) s.symbol.toUpperCase(): s.isin,
  };

  // Comprehensive map of popular Indian symbols to their official ISINs (Groww & Tickertape primary key)
  static const Map<String, String> _symbolAssetMap = {
    'RELIANCE': 'INE002A01018',
    'TCS': 'INE467B01029',
    'HDFCBANK': 'INE040A01034',
    'HDFC': 'INE040A01034',
    'INFY': 'INE009A01021',
    'ICICIBANK': 'INE090A01021',
    'SBIN': 'INE062A01020',
    'BHARTIARTL': 'INE397D01024',
    'ITC': 'INE154A01025',
    'KOTAKBANK': 'INE237A01028',
    'LT': 'INE018A01030',
    'AXISBANK': 'INE238A01034',
    'TATAMOTORS': 'INE155A01022',
    'MARUTI': 'INE585B01010',
    'SUNPHARMA': 'INE044A01036',
    'TITAN': 'INE280A01028',
    'BAJFINANCE': 'INE296A01024',
    'WIPRO': 'INE075A01022',
    'HCLTECH': 'INE860A01027',
    'ASIANPAINT': 'INE021A01026',
    'NTPC': 'INE733E01010',
    'POWERGRID': 'INE752E01010',
    'TATASTEEL': 'INE081A01020',
    'COALINDIA': 'INE522F01014',
    'ONGC': 'INE213A01029',
    'ADANIENT': 'INE423A01024',
    'ADANI': 'INE423A01024',
    'ADANIPORTS': 'INE742F01042',
    'ADANIENSOL': 'INE931S01010',
    'ADANIGREEN': 'INE364U01010',
    'ADANIPOWER': 'INE814H01011',
    'ATGL': 'INE399L01023',
    'AWL': 'INE699H01017',
    'CANBK': 'INE476A01014',
    'CANARA': 'INE476A01014',
    'NBCC': 'INE095N01031',
    'ABSLAMC': 'INE647O01011',
    'OLAELEC': 'INE0K1601019',
    'OLA': 'INE0K1601019',
    'ZOMATO': 'INE758T01015',
    'PAYTM': 'INE982J01020',
    'JIOFIN': 'INE758E01017',
    'TMPV': 'INE155A01022',
    'HAL': 'INE066F01012',
    'BEL': 'INE263A01024',
    'IRFC': 'INE053F01010',
    'PFC': 'INE134E01011',
    'RECLTD': 'INE020B01018',
    'VEDL': 'INE205A01025',
    'BHEL': 'INE257A01026',
    'IOC': 'INE242A01010',
    'BPCL': 'INE029A01011',
    'GAIL': 'INE129A01019',
    'NESTLEIND': 'INE239A01024',
    'HINDUNILVR': 'INE030A01027',
    'DIVISLAB': 'INE361B01024',
    'CIPLA': 'INE059A01026',
    'DRREDDY': 'INE089A01023',
    'BAJAJ-AUTO': 'INE917I01010',
    'HEROMOTOCO': 'INE158A01026',
    'EICHERMOT': 'INE066A01021',
    'TECHM': 'INE669C01036',
    'LTIM': 'INE214T01019',
    'INDUSINDBK': 'INE095A01012',
    'GRASIM': 'INE047A01021',
    'ULTRACEMCO': 'INE481G01011',
    'JSWSTEEL': 'INE019A01038',
    'HINDALCO': 'INE038A01020',
    'TRENT': 'INE849A01020',
    'JKPAPER': 'INE789E01012',
    'JKPA': 'INE789E01012',
    'CAMS': 'INE596I01020',
    'ANGELONE': 'INE732I01013',
    'NAZARA': 'INE407I01027',
    'IREDA': 'INE202E01016',
    'RVNL': 'INE415G01027',
    'SUZLON': 'INE040H01021',
    'IDEA': 'INE669E01016',
    'YESBANK': 'INE528G01035',
    'CDSL': 'INE736A01011',
    'MCX': 'INE745G01035',
    'COCHINSHIP': 'INE704P01017',
    'MAZDOCK': 'INE249Z01012',
    'POLYCAB': 'INE455K01017',
    'KEI': 'INE878B01027',
    'DIXON': 'INE935N01020',
    'KALYANKJIL': 'INE303R01014',
    'DMART': 'INE192R01011',
    'MOTHERSON': 'INE775A01035',
    'VBL': 'INE200M01021',
    'PIDILITIND': 'INE318A01026',
    'HAVELLS': 'INE176B01034',
    'INDIGO': 'INE646L01027',
    'CHOLAFIN': 'INE121A01024',
    'PERSISTENT': 'INE262H01013',
    'OFSS': 'INE881D01027',
    'MAXHEALTH': 'INE027H01010',
    'MANAPPURAM': 'INE522D01027',
    'MUTHOOTFIN': 'INE414G01012',
    'FEDERALBNK': 'INE171A01029',
    'IDFCFIRSTB': 'INE092T01019',
    'PNB': 'INE160A01022',
    'BANKBARODA': 'INE077A01010',
    'UNIONBANK': 'INE692A01016',
    'SWIGGY': 'INE00H001014',
    'DELHIVERY': 'INE148O01028',
    'SAIL': 'INE114A01011',
    'TATAPOWER': 'INE245A01021',
    'TVSMOTOR': 'INE494B01023',
  };

  static String? getOfficialLogoUrl(String symbol, {String? isin}) {
    final cleanSym = symbol.replaceAll(RegExp(r'\.(NS|BO)$'), '').trim().toUpperCase();
    if (isin != null && isin.isNotEmpty && isin.startsWith('IN')) {
      return 'https://assets-netstorage.groww.in/stock-assets/logos/$isin.png';
    }
    if (_symbolAssetMap.containsKey(cleanSym)) {
      final isinCode = _symbolAssetMap[cleanSym]!;
      return 'https://assets-netstorage.groww.in/stock-assets/logos/$isinCode.png';
    }
    if (_directoryIsinMap.containsKey(cleanSym)) {
      final dirIsin = _directoryIsinMap[cleanSym]!;
      if (dirIsin.isNotEmpty && dirIsin.startsWith('IN')) {
        return 'https://assets-netstorage.groww.in/stock-assets/logos/$dirIsin.png';
      }
    }
    return 'https://assets-netstorage.groww.in/stock-assets/logos/$cleanSym.png';
  }

  Widget _buildFallbackAvatar(String cleanSym) {
    final letters = cleanSym.length >= 2 ? cleanSym.substring(0, 2) : cleanSym;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF0D9488).withOpacity(0.12),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
      ),
      alignment: Alignment.center,
      child: Text(
        letters,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: fontSize,
          color: const Color(0xFF0D9488),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cleanSym = symbol.replaceAll(RegExp(r'\.(NS|BO)$'), '').trim().toUpperCase();
    final logoUrl = getOfficialLogoUrl(cleanSym, isin: isin);

    if (logoUrl == null) {
      return _buildFallbackAvatar(cleanSym);
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: ClipOval(
        child: Padding(
          padding: const EdgeInsets.all(4.0),
          child: Image.network(
            logoUrl,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) {
              // Primary Groww logo failed -> try secondary Tickertape CDN
              final secUrl = 'https://assets.tickertape.in/stock-logos/$cleanSym.png';
              return Image.network(
                secUrl,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _buildFallbackAvatar(cleanSym),
              );
            },
            loadingBuilder: (context, child, loadingProgress) {
              if (loadingProgress == null) return child;
              return _buildFallbackAvatar(cleanSym);
            },
          ),
        ),
      ),
    );
  }
}
