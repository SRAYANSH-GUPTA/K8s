# Flutter Integration Guide

## Quick Setup for Flutter App

### 1. Add Dependencies

Add to your `pubspec.yaml`:

```yaml
dependencies:
  http: ^1.1.0
  web_socket_channel: ^2.4.0
  shared_preferences: ^2.2.2  # For storing cookies locally
```

### 2. Create Game Service Class

```dart
// lib/services/game_service.dart

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

class GameService {
  static const String baseUrl = 'https://your-server.com';
  static const String wsUrl = 'wss://your-server.com:8081';

  // For local testing, use:
  // static const String baseUrl = 'http://localhost:8080';
  // static const String wsUrl = 'ws://localhost:8081';

  WebSocketChannel? _channel;
  String? _jwtToken;

  // Initialize with JWT token
  void initialize(String jwtToken) {
    _jwtToken = jwtToken;
  }

  // Method 1: HTTP Score Update (Simpler, recommended for most cases)
  Future<Map<String, dynamic>> updateScoreHTTP({
    required String cookies,
    required String studentNumber,
    required String name,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl:8081/api/score/update'),
      headers: {
        'Authorization': 'Bearer $_jwtToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'cookies': cookies,
        'student_number': studentNumber,
        'name': name,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to update score: ${response.body}');
    }
  }

  // Method 2: WebSocket Connection (For real-time updates)
  void connectWebSocket({
    required Function(Map<String, dynamic>) onMessage,
    required Function(dynamic) onError,
  }) {
    _channel = WebSocketChannel.connect(
      Uri.parse('$wsUrl/ws?token=$_jwtToken'),
    );

    _channel!.stream.listen(
      (message) {
        final data = jsonDecode(message);
        onMessage(data);
      },
      onError: onError,
      onDone: () {
        print('WebSocket connection closed');
      },
    );
  }

  // Send score update via WebSocket
  void updateScoreWS({
    required String cookies,
    required String studentNumber,
    required String name,
  }) {
    if (_channel == null) {
      throw Exception('WebSocket not connected');
    }

    _channel!.sink.add(jsonEncode({
      'type': 'update_score',
      'payload': {
        'cookies': cookies,
        'student_number': studentNumber,
        'name': name,
      }
    }));
  }

  // Get global leaderboard
  Future<List<dynamic>> getGlobalLeaderboard({int limit = 50, int offset = 0}) async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/leaderboard/global?limit=$limit&offset=$offset'),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data['leaderboard'];
    } else {
      throw Exception('Failed to fetch leaderboard');
    }
  }

  // Get branch leaderboard
  Future<List<dynamic>> getBranchLeaderboard(String branchCode, {int limit = 50, int offset = 0}) async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/leaderboard/branch/$branchCode?limit=$limit&offset=$offset'),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data['leaderboard'];
    } else {
      throw Exception('Failed to fetch branch leaderboard');
    }
  }

  // Get my rank
  Future<Map<String, dynamic>> getMyRank() async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/leaderboard/my-rank'),
      headers: {
        'Authorization': 'Bearer $_jwtToken',
      },
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch rank');
    }
  }

  // Get my cookies
  Future<Map<String, dynamic>> getMyCookies() async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/games/cookies'),
      headers: {
        'Authorization': 'Bearer $_jwtToken',
      },
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else if (response.statusCode == 404) {
      return {}; // No cookies yet
    } else {
      throw Exception('Failed to fetch cookies');
    }
  }

  // Close WebSocket
  void dispose() {
    _channel?.sink.close();
  }
}
```

### 3. Usage in Your Game WebView

```dart
// lib/screens/game_screen.dart

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/game_service.dart';

class GameScreen extends StatefulWidget {
  final String studentNumber;
  final String name;
  final String jwtToken;

  const GameScreen({
    required this.studentNumber,
    required this.name,
    required this.jwtToken,
  });

  @override
  _GameScreenState createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  late WebViewController _webViewController;
  late GameService _gameService;

  @override
  void initState() {
    super.initState();
    _gameService = GameService();
    _gameService.initialize(widget.jwtToken);
    _loadCookies();
  }

  // Load cookies from backend when game starts
  Future<void> _loadCookies() async {
    try {
      final cookieData = await _gameService.getMyCookies();
      if (cookieData.isNotEmpty) {
        final cookies = cookieData['cookies'];
        // Set cookies in WebView to restore game progress
        _setCookiesInWebView(cookies);
      }
    } catch (e) {
      print('No previous cookies found: $e');
    }
  }

  // Set cookies in WebView
  void _setCookiesInWebView(List<dynamic> cookies) {
    // Inject cookies into WebView
    final cookiesJson = jsonEncode(cookies);
    _webViewController.runJavascript('''
      localStorage.setItem('gameCookies', '$cookiesJson');
      // Or whatever your game uses to store data
    ''');
  }

  // Extract cookies from WebView when user exits
  Future<void> _saveCookies() async {
    try {
      // Get cookies from WebView
      final cookies = await _webViewController.runJavascriptReturningResult('''
        localStorage.getItem('gameCookies') || '[]'
      ''');

      // Remove quotes from JavaScript result
      String cleanCookies = cookies.toString().replaceAll('"', '');

      // Update score on backend
      final result = await _gameService.updateScoreHTTP(
        cookies: cleanCookies,
        studentNumber: widget.studentNumber,
        name: widget.name,
      );

      // Show rank update
      _showRankDialog(result);
    } catch (e) {
      print('Failed to save cookies: $e');
    }
  }

  void _showRankDialog(Map<String, dynamic> result) {
    final globalRank = result['global_rank'];

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Score Updated!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Total Points: ${result['total_points']}'),
            Text('Global Rank: #${globalRank['rank']}'),
            Text('Badge: ${globalRank['badge']}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        // Save cookies when user exits
        await _saveCookies();
        return true;
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Game'),
          actions: [
            IconButton(
              icon: Icon(Icons.save),
              onPressed: _saveCookies,
              tooltip: 'Save Progress',
            ),
          ],
        ),
        body: WebView(
          initialUrl: 'https://your-game-url.com',
          javascriptMode: JavascriptMode.unrestricted,
          onWebViewCreated: (controller) {
            _webViewController = controller;
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _gameService.dispose();
    super.dispose();
  }
}
```

### 4. Leaderboard Screen

```dart
// lib/screens/leaderboard_screen.dart

import 'package:flutter/material.dart';
import '../services/game_service.dart';

class LeaderboardScreen extends StatefulWidget {
  final String jwtToken;

  const LeaderboardScreen({required this.jwtToken});

  @override
  _LeaderboardScreenState createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late GameService _gameService;

  List<dynamic> _globalLeaderboard = [];
  List<dynamic> _branchLeaderboard = [];
  Map<String, dynamic>? _myRank;
  bool _isLoading = true;
  String _branchCode = '10'; // Default to CSE

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _gameService = GameService();
    _gameService.initialize(widget.jwtToken);
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);

    try {
      final results = await Future.wait([
        _gameService.getGlobalLeaderboard(),
        _gameService.getBranchLeaderboard(_branchCode),
        _gameService.getMyRank(),
      ]);

      setState(() {
        _globalLeaderboard = results[0] as List;
        _branchLeaderboard = results[1] as List;
        _myRank = results[2] as Map<String, dynamic>;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load leaderboard')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Leaderboard'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: 'Global'),
            Tab(text: 'My Branch'),
          ],
        ),
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_myRank != null) _buildMyRankCard(),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildLeaderboardList(_globalLeaderboard),
                      _buildLeaderboardList(_branchLeaderboard),
                    ],
                  ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: _loadData,
        child: Icon(Icons.refresh),
        tooltip: 'Refresh',
      ),
    );
  }

  Widget _buildMyRankCard() {
    final globalRank = _myRank!['global_rank'];
    final branchRank = _myRank!['branch_rank'];

    return Card(
      margin: EdgeInsets.all(16),
      elevation: 4,
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _buildRankInfo('Global', globalRank),
            VerticalDivider(),
            _buildRankInfo('Branch', branchRank),
          ],
        ),
      ),
    );
  }

  Widget _buildRankInfo(String title, Map<String, dynamic> rank) {
    return Column(
      children: [
        Text(title, style: TextStyle(fontSize: 12, color: Colors.grey)),
        SizedBox(height: 4),
        Text('#${rank['rank']}', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        SizedBox(height: 4),
        _buildBadge(rank['badge']),
        SizedBox(height: 4),
        Text('${rank['total_points']} pts', style: TextStyle(fontSize: 14)),
      ],
    );
  }

  Widget _buildBadge(String badge) {
    final colors = {
      'Legend': Colors.amber,
      'Master': Colors.purple,
      'Veteran': Colors.blue,
      'Expert': Colors.green,
      'Advanced': Colors.orange,
      'Beginner': Colors.grey,
    };

    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: colors[badge] ?? Colors.grey,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        badge,
        style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildLeaderboardList(List<dynamic> leaderboard) {
    if (leaderboard.isEmpty) {
      return Center(child: Text('No data available'));
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.builder(
        itemCount: leaderboard.length,
        itemBuilder: (context, index) {
          final entry = leaderboard[index];
          return ListTile(
            leading: CircleAvatar(
              child: Text('#${entry['rank']}'),
              backgroundColor: index < 3 ? Colors.amber : Colors.grey,
            ),
            title: Text(entry['name']),
            subtitle: Text('${entry['student_number']} • ${entry['branch_name']}'),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${entry['total_points']} pts', style: TextStyle(fontWeight: FontWeight.bold)),
                _buildBadge(entry['badge']),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }
}
```

### 5. Real-time Updates (Optional)

```dart
// lib/screens/leaderboard_realtime_screen.dart

class LeaderboardRealtimeScreen extends StatefulWidget {
  final String jwtToken;

  const LeaderboardRealtimeScreen({required this.jwtToken});

  @override
  _LeaderboardRealtimeScreenState createState() => _LeaderboardRealtimeScreenState();
}

class _LeaderboardRealtimeScreenState extends State<LeaderboardRealtimeScreen> {
  late GameService _gameService;
  List<dynamic> _leaderboard = [];

  @override
  void initState() {
    super.initState();
    _gameService = GameService();
    _gameService.initialize(widget.jwtToken);
    _loadLeaderboard();
    _connectWebSocket();
  }

  Future<void> _loadLeaderboard() async {
    final data = await _gameService.getGlobalLeaderboard();
    setState(() => _leaderboard = data);
  }

  void _connectWebSocket() {
    _gameService.connectWebSocket(
      onMessage: (data) {
        if (data['type'] == 'leaderboard_update') {
          // Reload leaderboard when someone's score changes
          _loadLeaderboard();

          // Show notification
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${data['payload']['name']} updated their score!'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
      onError: (error) {
        print('WebSocket error: $error');
      },
    );
  }

  @override
  void dispose() {
    _gameService.dispose();
    super.dispose();
  }

  // ... rest of the UI code similar to LeaderboardScreen
}
```

## 🎮 Cookie Format

Your game cookies should be in this format:

```json
[
  {
    "id": 30755,
    "pt": 180,
    "lp": 1767971007720
  },
  {
    "id": 29767,
    "pt": 100,
    "lp": 1767970482307
  }
]
```

Where:
- `id`: Game ID
- `pt`: Points earned in this game
- `lp`: Last played timestamp (milliseconds)

## 🔒 Security Notes

1. Store JWT token securely (use `flutter_secure_storage`)
2. Always use HTTPS/WSS in production
3. Don't expose JWT token in logs
4. Validate responses from backend

## 📱 Testing

```dart
// Test in your app
void testLeaderboard() async {
  final gameService = GameService();
  gameService.initialize('your_jwt_token');

  // Update score
  final result = await gameService.updateScoreHTTP(
    cookies: '[{"id":1,"pt":500,"lp":1234567890}]',
    studentNumber: '2310022',
    name: 'Test User',
  );

  print('Rank: ${result['global_rank']['rank']}');
  print('Points: ${result['total_points']}');
  print('Badge: ${result['global_rank']['badge']}');
}
```

## 🚀 Go Live Checklist

- [ ] Update `baseUrl` and `wsUrl` in GameService
- [ ] Test with production JWT tokens
- [ ] Verify CORS settings on backend
- [ ] Test WebView cookie persistence
- [ ] Test score updates after logout/login
- [ ] Test leaderboard refresh
- [ ] Add error handling for network issues
- [ ] Add loading states
- [ ] Test with multiple devices simultaneously

Done! 🎉
