Output demo.gif
Set Shell "bash"
Set FontSize 16
Set FontFamily "PlemolJP Console NF"
Set Width 1100
Set Height 640
Set Padding 16
Set TypingSpeed 70ms
Set Theme "Catppuccin Mocha"

Hide
Type "nvim -u /repo/vhs/init.lua -i NONE"
Enter
Wait+Screen /Demo: ready/
Show
Sleep 1s

Type ":KiriFiles"
Enter
Wait+Screen /Demo: Files ready/
Sleep 1200ms
Type "parser"
Wait+Screen /Demo: Parser matches/
Sleep 1500ms
Ctrl+n
Wait+Screen /Demo: Second match/
Sleep 900ms
Enter
Wait+Screen /Demo: Opened parser test/
Sleep 1500ms

Type ":KiriFiles"
Enter
Wait+Screen /Demo: Files reopened/
Sleep 700ms
Type "giji"
Wait+Screen /Demo: Migemo match/
Sleep 2s
Enter
Wait+Screen /Demo: Opened meeting notes/
Sleep 1500ms

Type ":DemoActions"
Enter
Wait+Screen /Demo: Custom actions/
Sleep 900ms
Type "build"
Wait+Screen /Demo: Build matches/
Sleep 1s
Ctrl+n
Wait+Screen /Demo: Release highlighted/
Sleep 700ms
Enter
Wait+Screen /Demo: Release selected/
Sleep 2s
Hide
Type ":qa!"
Enter
