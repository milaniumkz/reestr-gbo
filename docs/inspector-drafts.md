# Private inspector drafts

The home screen shows **Черновики**. **Продолжить** restores the selected form,
original photographs and saved step. Opening the profile/home or starting another
inspection preserves existing drafts. Saving never submits a business inspection
or creates a quality-control task. Only **Отправить** performs the existing
inspection submission/readiness/address workflow.

Partial forms are saved in a separate PostgreSQL InspectionDraft table, scoped
to the authenticated inspector and active inspection organization. QA/managers
cannot read them. JWT/session/identity gates apply. Original files stay in private
server storage and download through an owner-checked route; no external services
receive them. Inspection attachment reuses staged server files through the normal
inspection authorization, screening and quality notification path.

Browser IndexedDB is a per-user, per-draft outbox. Edits debounce for 300 ms locally
and two seconds remotely; navigation flushes immediately. If the network fails,
the local copy remains and a warning explains that the server save is incomplete.
A device must finish synchronization before its newest files can be available on
another device. Clearing site data removes unsynchronized local changes only.
Original bytes are unchanged. Version acknowledgements update metadata without
re-reading/copying every original photo.

Optimistic versions reject stale writes from another device instead of silently
overwriting a newer draft. Successful submission removes the private draft row
and its browser outbox entry, preserving other drafts. The additive migration
keeps its table on code rollback so saved drafts remain recoverable. Existing
inspection/certificate rows and identity templates are unchanged.

## Background checkpoints and recovery

Web inspection fields are checkpointed after a short typing debounce and when
leaving an input. Field and original-photo writes use the same draft UUID and a
serialized, version-checked queue. Queued obsolete form snapshots are coalesced;
transient transport failures retry in the background without changing the step
or displaying repeated alerts. Photo moderation and final submission checks are
still required. A failed connection does not require retaking an accepted photo.

An acknowledgement applies only to the exact locally stored form that was sent.
Its baseline is retained separately, so a reply for an earlier edit cannot mark
newer input as synchronized. Recovery retains unacknowledged local data when the
server still has that baseline or an initial record. Legacy checkpoints with
non-overlapping fields are merged field by field (including nested document maps),
retaining local originals and downloading additional server originals. The original
recorded GPS point remains anchored to the inspection. Genuinely divergent
versions are preserved instead of silently overwriting either copy.

BFCache return reacquires the editor lease without restoring fields over the
live form. The active inspection pointer also survives loss of tab storage;
explicitly leaving the form clears it. Browser/OS process termination can still
reload the page, but recovery resumes the same draft rather than starting over.
