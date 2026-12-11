# 🎰 Karaoke Roulette

A casino-style slot machine that picks who sings next and which song. A static page (`index.html`, no build step) with an optional Supabase backend for joining from phones.

**Play it:** https://lielgut.github.io/karaoke-roulette/

- Spins 1–3 performers and a song; respin any single reel or everything
- "Let's Sing!" opens the karaoke video on YouTube in a new tab
- Tracks performed songs and how many times each player sang (stored in the browser)
- 🍀 Fair odds (on by default): players who sang less get a slightly better chance of being picked, in random rounds and for the random seats of requests
- English and Hebrew (right-to-left)
- 📱 Live sessions: players scan a QR code and join from their phone (`join.html`) with a name and avatar; the phone shows when they're up
- 🔍 YouTube search in the song book, through a server function that holds the API key
- 🎶 Song queue: phones search the song book (or YouTube) and request a song, choosing 1–3 singers and who to sing with (empty seats are random). Requests get a fair slot: fewer performances and fewer songs already waiting come first. The host reorders, removes and adds 🎰 random rounds; SPIN plays the top of the queue, or a fully random round when it's empty. Requested songs are kept out of random picks.
- 🙋 Join a song: on someone else's request with open seats, other players can tap "I'm in". Interested players get the open seats; if there are more of them than seats, the reels pick among them only.
- 🎁 Surprise song: a phone can request "a random song I'll sing". No song is chosen until the entry comes up; then the reels pick it, so nobody knows it beforehand.

If the backend is unreachable the game works exactly as the local-only version: add names by hand, and add songs by link.

## Backend (Supabase)

- `supabase/migrations/` — tables (`rooms`, `players`, `queue`), row-level security, and functions for joining and for adding, editing and removing requests (fair ordering happens in `add_to_queue`)
- `supabase/functions/yt-search/` — YouTube search; reads the `YT_API_KEY` secret
- Everyone signs in anonymously, so "Allow anonymous sign-ins" must be on

Deploy changes with `supabase db push --remote` and `supabase functions deploy yt-search --no-verify-jwt`. The publishable key in the pages is public by design.

The built-in song list is `songs.js` (shared by the host and the phone page). Songs can also be edited in the app with **✏️ Edit songs**.
