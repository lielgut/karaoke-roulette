# 🎰 Karaoke Roulette

A casino-style slot machine that picks who sings next and which song. A static page (`index.html`, no build step) with an optional Supabase backend for joining from phones.

**Play it:** https://lielgut.github.io/karaoke-roulette/

- Spins 1–3 performers and a song; respin any single reel or everything
- "Let's Sing!" opens the karaoke video on YouTube in a new tab
- Tracks performed songs and how many times each player sang (stored in the browser)
- 🍀 Fair odds: players who sang less get a better chance
- English and Hebrew (right-to-left)
- 📱 Live sessions: players scan a QR code and join from their phone (`join.html`) with a name and avatar; the phone shows when they're up
- 🔍 YouTube search in the song book, through a server function that holds the API key

If the backend is unreachable the game works exactly as the local-only version: add names by hand, and add songs by link.

## Backend (Supabase)

- `supabase/migrations/` — tables (`rooms`, `players`), row-level security and the `find_room` / `join_room` functions
- `supabase/functions/yt-search/` — YouTube search; reads the `YT_API_KEY` secret
- Everyone signs in anonymously, so "Allow anonymous sign-ins" must be on

Deploy changes with `supabase db push --remote` and `supabase functions deploy yt-search --no-verify-jwt`. The publishable key in the pages is public by design.

The built-in song list is `BUILT_IN_SONGS` at the top of the script in `index.html`. Songs can also be edited in the app with **✏️ Edit songs**.
