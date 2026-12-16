-- Optional, room-member-only signaling for Clique's WebRTC voice chat.
-- Apply after schema.sql. Audio itself is sent peer-to-peer by WebRTC and is
-- not written to the docs table. This policy protects the private broadcast
-- channel used only to exchange WebRTC offers, answers, and ICE candidates.

create policy "Clique voice members can receive signaling"
  on realtime.messages for select to authenticated
  using (
    realtime.topic() ~ '^clique-voice-[A-Z0-9]{5}$'
    and exists (
      select 1 from public.docs d
      where d.parent = 'rooms/' || substring(realtime.topic() from 14) || '/members'
        and d.id = auth.uid()::text
    )
  );

create policy "Clique voice members can send signaling"
  on realtime.messages for insert to authenticated
  with check (
    realtime.topic() ~ '^clique-voice-[A-Z0-9]{5}$'
    and exists (
      select 1 from public.docs d
      where d.parent = 'rooms/' || substring(realtime.topic() from 14) || '/members'
        and d.id = auth.uid()::text
    )
  );
