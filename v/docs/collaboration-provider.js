import * as Y from 'yjs';
import { applyAwarenessUpdate, encodeAwarenessUpdate } from 'y-protocols/awareness';

const REMOTE = Symbol('aleia-remote-update');

function toBase64(bytes) {
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

function fromBase64(value) {
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

/**
 * Connect a Y.Doc to Aleia's private Supabase channel and append-only update log.
 * seed(ydoc) is called only when no snapshot exists yet; it should populate the
 * Y.Doc from the document's existing HTML before the first snapshot is written.
 */
export async function connectAleiaDocument({ client, documentId, userId, ydoc, awareness, seed, onStatus, onError }) {
  if (!client || !documentId || !userId || !ydoc) throw new Error('A signed-in user and document are required.');

  const channel = client.channel(`aleia-doc:${documentId}`, {
    config: { private: true, broadcast: { ack: true }, presence: { key: userId } },
  });
  let ready = false;
  let closed = false;
  let pendingRemote = [];
  let persistQueue = Promise.resolve();
  let errorReported = false;
  const reportError = (error) => {
    console.error('Aleia collaboration error', error);
    if (!errorReported) { errorReported = true; onError?.(error); }
  };
  let resolveReady;
  let rejectReady;
  const readyPromise = new Promise((resolve, reject) => { resolveReady = resolve; rejectReady = reject; });

  const applyRemote = (encoded) => {
    try { Y.applyUpdate(ydoc, fromBase64(encoded), REMOTE); }
    catch (error) { console.error('Could not apply a collaborative update', error); }
  };

  channel.on('broadcast', { event: 'y-update' }, ({ payload }) => {
    if (!payload?.update || payload.userId === userId) return;
    if (!ready) pendingRemote.push(payload.update);
    else applyRemote(payload.update);
  });
  if (awareness) channel.on('broadcast', { event: 'awareness' }, ({ payload }) => {
    if (payload?.update) {
      try { applyAwarenessUpdate(awareness, fromBase64(payload.update), REMOTE); }
      catch (error) { console.error('Could not apply collaborator cursor update', error); }
    }
  });

  const { error: channelError } = await new Promise((resolve) => {
    channel.subscribe((status, error) => {
      onStatus?.(status);
      if (status === 'SUBSCRIBED') resolve({ error: null });
      else if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT' || status === 'CLOSED') {
        resolve({ error: error || new Error(`Realtime channel ${status.toLowerCase()}.`) });
      }
    });
  });
  if (channelError) throw channelError;

  const snapshotQuery = await client.from('aleia_document_collab_snapshots')
    .select('snapshot_b64').eq('document_id', documentId).maybeSingle();
  if (snapshotQuery.error) throw snapshotQuery.error;

  if (snapshotQuery.data?.snapshot_b64) {
    applyRemote(snapshotQuery.data.snapshot_b64);
  } else {
    const inserted = await client.from('aleia_document_collab_snapshots')
      .insert({ document_id: documentId, snapshot_b64: null, created_by: userId });
    if (inserted.error) {
      // A second editor may have claimed seeding. Wait for its snapshot rather
      // than seeding independently, which would duplicate the initial content.
      let winner;
      for (let attempt = 0; attempt < 20; attempt++) {
        await new Promise((resolve) => setTimeout(resolve, 150));
        winner = await client.from('aleia_document_collab_snapshots')
          .select('snapshot_b64').eq('document_id', documentId).single();
        if (winner.error) throw inserted.error;
        if (winner.data?.snapshot_b64) break;
      }
      if (!winner?.data?.snapshot_b64) throw new Error('Another editor is still opening this document. Please retry.');
      applyRemote(winner.data.snapshot_b64);
    } else {
      if (seed) await seed(ydoc);
      const snapshot = toBase64(Y.encodeStateAsUpdate(ydoc));
      const completed = await client.from('aleia_document_collab_snapshots')
        .update({ snapshot_b64: snapshot }).eq('document_id', documentId).eq('created_by', userId);
      if (completed.error) throw completed.error;
    }
  }

  // Read the durable tail after subscribing. Broadcast messages received during
  // this read are queued and merged after the database history is applied.
  for (let from = 0; ; from += 500) {
    const { data, error } = await client.from('aleia_document_collab_updates')
      .select('update_b64').eq('document_id', documentId).order('id', { ascending: true })
      .range(from, from + 499);
    if (error) throw error;
    for (const row of data || []) applyRemote(row.update_b64);
    if (!data || data.length < 500) break;
  }

  ready = true;
  for (const update of pendingRemote) applyRemote(update);
  pendingRemote = [];
  resolveReady();

  const onUpdate = (update, origin) => {
    if (closed || !ready || origin === REMOTE) return;
    const encoded = toBase64(update);
    persistQueue = persistQueue.then(async () => {
      const { error } = await client.from('aleia_document_collab_updates').insert({
        document_id: documentId, update_b64: encoded, created_by: userId,
      });
      if (error) throw error;
    }).catch(reportError);
    channel.send({ type: 'broadcast', event: 'y-update', payload: { userId, update: encoded } })
      .then((result) => { if (result?.status && result.status !== 'ok') reportError(new Error(`Realtime broadcast returned ${result.status}.`)); })
      .catch(reportError);
  };
  ydoc.on('update', onUpdate);

  const onAwareness = ({ added, updated, removed }, origin) => {
    if (closed || origin === REMOTE) return;
    const changed = [...added, ...updated, ...removed];
    if (!changed.length) return;
    const encoded = toBase64(encodeAwarenessUpdate(awareness, changed));
    channel.send({ type: 'broadcast', event: 'awareness', payload: { update: encoded } })
      .then((result) => { if (result?.status && result.status !== 'ok') reportError(new Error(`Cursor broadcast returned ${result.status}.`)); })
      .catch(reportError);
  };
  awareness?.on('update', onAwareness);

  channel.track({ userId, joinedAt: new Date().toISOString() });

  return {
    ready: readyPromise,
    channel,
    close: async () => {
      closed = true;
      ydoc.off('update', onUpdate);
      awareness?.off('update', onAwareness);
      await persistQueue;
      await client.removeChannel(channel);
    },
  };
}

export { Y };
