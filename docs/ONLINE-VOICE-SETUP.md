# Optional voice chat setup

Clique's online rooms can offer an opt-in, peer-to-peer voice chat. The room host enables it when creating a room; each player must separately tap **Join voice** and grant microphone access. Players can mute or leave at any time. Solo games never show voice controls.

## Supabase setup

The two policies in [`supabase/voice-chat.sql`](../supabase/voice-chat.sql) are applied in the Clique Supabase project. If setting up another project, run each `CREATE POLICY` statement as its own query in the Supabase SQL Editor, after the room/member tables are installed. This adds private Realtime broadcast policies that only allow authenticated members of the matching room to exchange WebRTC signaling. Do not make the signaling channel public to avoid this setup.

The deployed room service must create member documents at `rooms/<ROOM_CODE>/members/<AUTH_USER_ID>`, as the existing client expects. The migration checks that membership before allowing broadcast receive/send.

## Browser requirements and known limits

- Use HTTPS (GitHub Pages already serves HTTPS) and approve microphone access after tapping **Join voice**.
- The current client uses public STUN servers for direct WebRTC connections. Some mobile, school, corporate, and restrictive networks need a TURN relay; on those networks voice can fail until a TURN service with short-lived credentials is configured.
- Audio is transmitted live between opted-in players and is not stored by the game. Supabase Realtime carries the connection negotiation only. This statement should be rechecked against production configuration before publishing the privacy notice.
- Voice is not currently recorded or reviewable by moderators, and the existing chat report button does not report spoken audio. Add a way to report or block a voice participant and define a response process before opening voice chat to the public.
- The native Capacitor builds may need platform microphone permission configuration and device testing before voice is enabled in the app stores.

## Avatar art

The included head choices are generic emoji-style archetypes. Named Disney, Marvel, DC, Nickelodeon, or other franchise characters and logos need permission or a commercial license from the relevant rights holders. Player-selected photos are cropped and kept in local browser storage by the current implementation; they are not uploaded or shown to other players.
