# FORK NOTES: Initially aimed at retrieving GKLocalPlayer auth details for third party authentication. 
Changed in fork:
 - plugins link the prebuilt SwiftGodotRuntime from SwiftGodotBinary; `.github/workflows/build-ios.yml` builds them, checks the registered API against `api.txt`, and on a `v*` tag releases the zip (frameworks plus one `.gdextension` per plugin, laid out to copy into `addons/`)
 - added a Display plugin reporting the live interface orientation
 - added callback for GKLocalPlayer's `func fetchItemsForIdentityVerificationSignature() async throws -> (URL, Data, Data, UInt64)`

Original README
----

Some swift based extensions for iOS/macOS functionality, built on [SwiftGodot](https://github.com/migueldeicaza/SwiftGodot). 

Everything is provided as-is, I've tried to keep things simple and readable to make up for the (current) lack of documentation.

## Usage

In this fork, `bash ci/build.sh ios|macos` builds into `out/`; the iOS build also writes each plugin's `.gdextension`. Upstream's hand-written form looks like:
```
[configuration]
entry_symbol = "swift_entry_point"
compatibility_minimum = 4.2

[libraries]
macos.debug = "res://addons/macos/libGameCenter.dylib"
macos.release = "res://addons/macos/libGameCenter.dylib"
ios.debug = "res://addons/ios/GameCenter.framework"
ios.release = "res://addons/ios/GameCenter.framework"

[dependencies]
macos.debug = {"res://addons/macos/libSwiftGodot.dylib" : ""}
macos.release = {"res://addons/macos/libSwiftGodot.dylib" : ""}
ios.debug = {"res://addons/ios/SwiftGodot.framework" : ""}
ios.release = {"res://addons/ios/SwiftGodot.framework" : ""}
```

In order to use the plugin in your godot project you have to do some workarounds because of how GDScript works. For example: while you can create an instance of the GameCenter class directly you can't limit it to a specific platform. This means that if you publish on iOS and Android you need to build the GameCenter plugin for Android, which doesn't make sense. And if you develop on both macOS and Windows you have to build the plugins for Windows as well.

To get around this you have to use Variants like so:
```gdscript
var _game_center: Variant = null

func _init() -> void:
  if _game_center == null && ClassDB.class_exists("GameCenter"):
    _game_center = ClassDB.instantiate("GameCenter")
```
Which means you will not get any code completion or help at all.

This also means that you can only get Variants back from the plugin, which means you need to know what type is returned for any specific function, which you find in the swift classes themselves.

For example, in order to get GameCenter friends you do something like this
```gdscript
func get_friends(on_complete: Callable) -> void:
  _game_center.load_friends(func(error: Variant, data: Variant) -> void:
    var friends: Array[Friend] = []
    if error != OK:
      on_complete.call(friends)
      return

    for entry: Variant in data:
      var friend: Friend = Friend.new()
      friend.alias = entry.alias
      friend.display_name = entry.displayName
      friend.game_player_id = entry.gamePlayerID
      friend.team_player_id = entry.teamPlayerID
      friend.is_invitable = entry.isInvitable
      friends.append(friend)

    on_complete.call(friends)
```

Fortunately, this pattern works for most of your interaction with the plugins.

**IMPORTANT NOTE:** Remember that you need to specify the correct number of arguments or Godot will just fail silently, this is why callbacks from swift has to look like this:
```swift
onComplete.callDeferred(Variant(LeaderboardError.failedToLoadEntries.rawValue), nil, nil, Variant(0))
```

## Currently supports:

**GameCenter**
- Authentication
- Leaderboards
  - Post score
  - Open overlay
  - Get leaderboard data
- Friends
  - Get list of friends
  - Open Friends overlay
  - Friend invites
- Achievements
  - Reward achievements
  - Open overlay
  - Get achievement data
- Matchmaking
- Challenges

**Bonjour**
- LAN discovery
  - Listener
  - Browser (find active listeners)
  - Endpoint resolution

**InAppPurchase**
- Get list of products
- Purchase product

**Device**
- Taptic Engine (Simple taps & extended vibrations)

**OS**
- Settings.bundle support (Read and write from app settings under system settings)

## TODO: (assuming I can figure it out)

Basic plugin documentation (for now, feel free to create an issue with a question)

**GameCenter**
- macOS Support (should mostly work but opening overlays doesn't)

**Bonjour**
- Bluetooth discovery

**iCloud**
- Cloud saves

**Device**
- Gyroscope
- Taptic Engine (Play vibration from sound or external file)
