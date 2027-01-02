# Spotify in Foray

Type `sp` and a space in Foray to see your playlists, or `sp daft punk` to search. ↩ plays, ⌘↩ adds to the queue, ⌥↩ adds to one of your playlists, and ⇥ opens a playlist or album.

Play, pause, next and previous work as soon as the Spotify app is installed. Searching and your lists need the connection below. You make it once, in about three minutes.

## What you need

- The Spotify app on this Mac.
- Spotify Premium. Spotify [asks it](https://developer.spotify.com/documentation/web-api/concepts/apps) of everyone who makes an app there.

## Why an app of your own?

An app that talks to Spotify has to be registered with them, and one made by a person rather than a company may have five other users at most. Foray can't share one with everybody, so you register one for yourself. It is only a name and a number: there is nothing to program. Your searches go straight from your Mac to Spotify.

## Connect

1. In Foray press **⌘,** and choose **Spotify**.
2. Press **Open Spotify's Dashboard**, log in with your Spotify account, and accept the terms if Spotify asks.
3. Press **Create app** and fill in:

   | Field | What to enter |
   | --- | --- |
   | App name | Anything, such as `Foray on my Mac` |
   | App description | Anything, such as `For myself` |
   | Redirect URI | `http://127.0.0.1:43821/callback`, then **Add** if there is such a button. Foray has a Copy button for it |

   If it asks which APIs you will use, choose **Web API**. Accept the terms and press **Save**.
4. Copy the **Client ID** from your app's page. Foray never needs the client *secret*.
5. Paste it into **Client ID** in Foray and press **Connect…**
6. Your browser opens Spotify's page. Allow it, and close the tab when it says *Done*.

The first time you play something, macOS asks whether Foray may control Spotify. Allow it.

## What Foray may do

Spotify shows you this list when you connect.

| Foray asks to | for |
| --- | --- |
| see your saved songs, recent plays and private playlists | showing them under `sp` |
| change your playlists | ⌥↩, which adds a song. Foray never removes anything |
| see and control what plays | the queue, and playing Liked Songs on this Mac |

The sign-in is kept in this Mac's Keychain. Lists and results are only kept in memory. To stop: **Disconnect** in Foray, and **Remove access** on [your Spotify account's page](https://www.spotify.com/account/apps/).

## When something doesn't work

| You see | Do this |
| --- | --- |
| `INVALID_CLIENT` in the browser | The Client ID or the Redirect URI isn't the same on both sides. Use `127.0.0.1`: Spotify [doesn't accept](https://developer.spotify.com/documentation/web-api/concepts/redirect_uri) `localhost` |
| Spotify refused. Is your account under User Management… | You connected with another Spotify account than the app's owner. Add it in the dashboard under **User Management** |
| Spotify signed Foray out. Connect again | Spotify [ends every sign-in after six months](https://developer.spotify.com/documentation/web-api/concepts/refresh-tokens), or you removed Foray's access. Press **Connect…** |
| Too many requests, or your app has used up its requests | Wait as long as it says. [The limit](https://developer.spotify.com/documentation/web-api/concepts/quota-modes) is Spotify's |
| Spotify keeps the songs of this playlist to itself | Spotify's own playlists can't be listed by other apps. ↩ still plays them |
| Nothing is playing on Spotify | The queue needs something that plays. Play a song first |
| Nothing plays | System Settings → Privacy & Security → Automation → Foray: turn Spotify on |

`~/Library/Application Support/Foray/log.txt` says what Spotify answered. It never holds what you searched for.

`sp` shows nothing? A quicklink or agent word of yours called `sp` comes first, and Spotify can be turned off under Settings → Search.

## Keep to Spotify's rules

Your app is for you and up to five people you add to it, and not for anything commercial. Foray is not made by Spotify or connected to it. What Spotify says: [its developer terms](https://developer.spotify.com/terms).
