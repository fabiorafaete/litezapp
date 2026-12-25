## [Unreleased]

### Added

- **LiteZapp manual**, in **Help > Manual**: how to use each feature, step by step, grouped by subject, with a search.
- **`Ctrl+S` saves the file** of the selected message: photo, video, audio, voice message or document.
- **`Alt+Enter` opens the text and the info** of the selected message in one window, even when it has a link or is media with a caption. The text comes first, to read line by line and copy a part, and with `Tab` come the time, the delivery, the mentions and the reactions. In the Application key menu, **Read full text** and **Message info** became **Message text and info**.
- On the Calls tab, the Delete key removes the selected call from LiteZapp, after you confirm, and Ctrl+Shift+Delete clears the whole call history in LiteZapp, from anywhere on the screen. The Create call link button got the Alt+K shortcut. The calls stay on the phone, and syncing with WhatsApp brings the history back, as before.
- One-to-one calls made or received in LiteZapp go into WhatsApp's call history, in the same format the phone uses, and show up on the phone and other devices.
- **Muse (WhatsApp assistant)** when enabled on your account: shows up in chat search, receives full messages and links, and shows the **Get started** button on WhatsApp's official announcement message.
- **Count unread by messages or by chats**, in **Settings > General**. By chats, 10 messages from one group count as one. It applies to the window title, the tray icon and the global shortcut that says what is unread.
- **Shortcuts to delete, clear and leave**. In the chat list, `Delete` deletes the selected chat and `Shift+Delete` clears its messages; with several selected, they apply to all of them. Inside a chat, `Shift+Delete` clears the open chat. `Alt+S` leaves the group or community, or unfollows the channel, in the list or with the chat open. Where there is nothing to leave, the key does what it always did. All of them ask first, and the keys can be changed in **Settings > Shortcuts**.
- **`Alt+M` opens More options of the home screen**, from anywhere outside the chat: new group, new community, starred messages and the others. Inside a chat, it still opens the options of that chat. For the menu bar, release `Alt` and then press `M`.
- **PIN for the locked chats**, in **Settings > General > PIN and hiding**. The PIN is for this computer and comes with a recovery key, in case you forget it. You can hide the **Locked chats** row and open them by typing the PIN or a secret code in the chat search. The screen shows dots instead of the PIN, and the screen reader says the digits. They close when you minimize, go to the tray or switch tabs, after some time without use, or at once with `Ctrl+Shift+K`.
- **`Ctrl+Backspace` deletes the last word** before the cursor, in the message field and in any other text field. `Ctrl+Z` brings it back.

### Changed

- **Shortcut help (`F1`)** that is quicker to read: one short line for each shortcut, grouped by subject. Commands without a shortcut are no longer listed.
- **Fewer stops on `Tab`** after the messages: the list of links and the buttons that repeated `Enter` or a shortcut are gone. **Save** and **Transcribe** are no longer buttons: they are on the Application key, `Ctrl+S` and `Ctrl+T`. `Shift+Tab` in the message field goes straight to the messages. On a photo, video or audio with a link in the caption, the link opens with the **Open link** button.
- **Include my voice**, in the **Record system audio** menu, is now a check box: `Space` or `Enter` checks or unchecks it, and the menu stays open for you to choose what to record.
- **Raising or lowering your hand** in a group call is now `Ctrl+H`, instead of `Alt+H`.
- **The call buttons say their shortcut**, such as **End (Alt+Shift+R)** and **Microphone on (Ctrl+D)**. If you change a shortcut in Settings, the button shows the new one.

### Fixed

- **Computer sound with quality**: when recording only some programs, the sound came out muffled and noisy, as if it were heavily compressed. Now it is captured without loss and sent with four times the quality, also when recording all system audio. The file is larger, about 2 MB per minute.
- **Forwarding an audio, photo, video or document** from someone else first sent a message with only their name. Now only the file goes, as on the phone. And when LiteZapp no longer has the data of the file, it says that it can't be forwarded, instead of sending the name of its type as text in its place.
- **Archived chats**: a chat archived on the phone could show up among the others in LiteZapp, mostly in the first sync, or go back to its earlier state later. Now it stays in **Archived**, and archiving or unarchiving on the phone applies here too.
- **Archiving and unarchiving** in LiteZapp now also applies on the phone and the other devices. Before, the change stayed only in LiteZapp.
- **Muted chats**: a chat muted on the phone could notify and go into the unread count, mostly a group with no messages in LiteZapp yet or right after the program opened.
- **Show a notification when a message arrives** unchecked: the screen reader still spoke the messages with another program in front. Now only the sound plays, and it is turned off in **Program sounds**.
- **Repeated status**: when someone posted a video or a photo, sometimes one more status showed up right after it, repeating the one before or saying the media couldn't be downloaded. It was the high quality copy that WhatsApp sends along. Now it doesn't show up, as on the phone.
- Opening a chat right after starting LiteZapp, while it was still connecting or syncing, froze the window for about two seconds. Now the chat opens at once with the messages saved on this computer, and the new ones arrive right after, as before.
- Deleting a chat in LiteZapp now deletes it on the phone and the other devices too, also when deleting all chats. A deleted chat, or a group you left and deleted, no longer comes back to the list by itself. The chat returns only with a new message, and the group when you join it again.
- Connecting with a phone number works again. Before, it said "Couldn't generate the code: info query returned status 400: bad-request". The number can be typed with or without + and the country code, with 00, with or without the 0 before the area code, from any country.
- **Letters of the call buttons**: no button of the call window uses `Alt+A` or `Alt+R` anymore, which looked like answering and ending.
- **Accidental selection**: when going back to the messages with `Shift+Tab` and pressing an arrow before releasing `Shift`, the list started selecting messages. Now it only moves. And `Shift+arrows` selects one message at a time, without also selecting the one you were on.
- **Audio files you send** now go complete, with their length and format, as the official WhatsApp does. A stereo `.ogg`, which the iPhone did not play, is converted to `.m4a` only to be sent, still in stereo. So is the recording of the sound of the computer, which is why it arrives as an audio file and not as a voice message. Your file does not change. Above 30 minutes, it goes as it is.
- **Documents that became `.bin`**: a photo, video or audio sent as a document arrived with the wrong file extension. Now it arrives with the right type, and a document you receive keeps the extension of its original name. Forwarding an old document also corrects its type. An old audio of yours, which did not arrive or play when forwarded, is sent again as a file, without the forwarded mark.
- **Photos and videos you send** go with their size and a small image, and the video also with its length, as in the official WhatsApp.
- **Length of the audio you receive**: when the sender leaves out the length of an MP3 or other audio, LiteZapp reads it from the file as soon as it is on the computer, and says it in the chat.
