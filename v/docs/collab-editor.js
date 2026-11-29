import { Editor } from '@tiptap/core';
import StarterKit from '@tiptap/starter-kit';
import Collaboration from '@tiptap/extension-collaboration';
import CollaborationCursor from '@tiptap/extension-collaboration-cursor';
import Image from '@tiptap/extension-image';
import Link from '@tiptap/extension-link';
import { Mark, mergeAttributes } from '@tiptap/core';
import { connectAleiaDocument, Y } from './collaboration-provider.js';
import { Awareness } from 'y-protocols/awareness';

let current = null;
const LOCAL_REMOTE = Symbol('local-remote');

function bytesToBase64(bytes) { let s=''; for(let i=0;i<bytes.length;i+=0x8000)s+=String.fromCharCode(...bytes.subarray(i,i+0x8000)); return btoa(s); }
function base64ToBytes(value) { const s=atob(value),a=new Uint8Array(s.length);for(let i=0;i<s.length;i++)a[i]=s.charCodeAt(i);return a; }

async function connectLocalDocument({documentId,userId,userName,ydoc,awareness,seed,onStatus,onError}) {
  const topic=`aleia-local:${documentId}`,stateKey=`${topic}:snapshot`,updatePrefix=`${topic}:update:`,lockKey=`${topic}:seed-lock`;
  const readUpdates=()=>{const out=[],base=localStorage.getItem(stateKey);if(base)out.push(base);for(let i=0;i<localStorage.length;i++){const key=localStorage.key(i);if(key?.startsWith(updatePrefix)){const value=localStorage.getItem(key);if(value)out.push(value)}}return out};
  let history=readUpdates();
  if(!history.length){
    const owner=crypto.randomUUID();
    if(!localStorage.getItem(lockKey))localStorage.setItem(lockKey,owner);
    if(localStorage.getItem(lockKey)===owner){
      try{await seed?.(ydoc);localStorage.setItem(stateKey,bytesToBase64(Y.encodeStateAsUpdate(ydoc)));}
      finally{localStorage.removeItem(lockKey)}
    }else{
      for(let i=0;i<40&&!history.length;i++){await new Promise(r=>setTimeout(r,50));history=readUpdates()}
      if(!history.length)throw new Error('Local collaboration seed timed out; close and reopen the document.');
    }
  }
  history=readUpdates();for(const update of history)Y.applyUpdate(ydoc,base64ToBytes(update),LOCAL_REMOTE);
  const bc=new BroadcastChannel(topic),handlers=[],peers=new Map();let localPresence=null,closed=false;
  const emit=(type,event,payload={})=>handlers.filter(h=>h.type===type&&h.event===event).forEach(h=>h.callback({payload}));
  const channel={
    on(type,filter,callback){handlers.push({type,event:filter.event,callback});return channel},
    send(message){if(!closed)bc.postMessage(message);return Promise.resolve({status:'ok'})},
    async track(payload){localPresence=payload;peers.set(userId,payload);bc.postMessage({kind:'presence',action:'join',userId,payload});emit('presence','sync');return 'ok'},
    presenceState(){return Object.fromEntries([...peers].map(([id,p])=>[id,[p]]))},
  };
  bc.onmessage=({data})=>{
    if(data?.kind==='presence'){
      if(data.action==='leave')peers.delete(data.userId);else if(data.userId!==userId)peers.set(data.userId,data.payload);
      emit('presence','sync');if(data.action==='join'&&data.userId!==userId&&localPresence)bc.postMessage({kind:'presence',action:'join',userId,payload:localPresence});return;
    }
    if(data?.type==='broadcast'&&data.event==='y-update'&&data.payload?.update)Y.applyUpdate(ydoc,base64ToBytes(data.payload.update),LOCAL_REMOTE);
    if(data?.type==='broadcast'&&data.event==='awareness'&&data.payload?.update)applyAwarenessUpdate(awareness,base64ToBytes(data.payload.update),LOCAL_REMOTE);
  };
  const onStorage=(event)=>{if(event.key?.startsWith(updatePrefix)&&event.newValue){try{Y.applyUpdate(ydoc,base64ToBytes(event.newValue),LOCAL_REMOTE)}catch(error){onError?.(error)}}};
  window.addEventListener('storage',onStorage);
  onStatus?.('SUBSCRIBED');
  const persist=(update)=>localStorage.setItem(`${updatePrefix}${crypto.randomUUID()}`,bytesToBase64(update));
  const onUpdate=(update,origin)=>{if(closed||origin===LOCAL_REMOTE)return;persist(update);bc.postMessage({type:'broadcast',event:'y-update',payload:{userId,update:bytesToBase64(update)}})};
  const onAwareness=({added,updated,removed},origin)=>{if(closed||origin===LOCAL_REMOTE)return;const ids=[...added,...updated,...removed];if(ids.length)bc.postMessage({type:'broadcast',event:'awareness',payload:{update:bytesToBase64(encodeAwarenessUpdate(awareness,ids))}})};
  ydoc.on('update',onUpdate);awareness.on('update',onAwareness);
  const leave=()=>{if(closed)return;closed=true;bc.postMessage({kind:'presence',action:'leave',userId});bc.close();window.removeEventListener('storage',onStorage);ydoc.off('update',onUpdate);awareness.off('update',onAwareness)};
  window.addEventListener('pagehide',leave,{once:true});
  return {channel,close:async()=>{leave();window.removeEventListener('pagehide',leave)}};
}

const PassageMark = Mark.create({
  name: 'passageLink', inclusive: false,
  addAttributes: () => ({ id: { default: null, parseHTML: (el) => el.getAttribute('data-p'), renderHTML: (attrs) => attrs.id ? { 'data-p': attrs.id } : {} } }),
  parseHTML: () => [{ tag: 'mark[data-p]' }],
  renderHTML: ({ HTMLAttributes }) => ['mark', mergeAttributes(HTMLAttributes, { class: 'linked-passage' }), 0],
});

const CommentMark = Mark.create({
  name: 'commentAnchor', inclusive: false,
  addAttributes: () => ({ id: { default: null, parseHTML: (el) => el.getAttribute('data-comment-anchor'), renderHTML: (attrs) => attrs.id ? { 'data-comment-anchor': attrs.id } : {} } }),
  parseHTML: () => [{ tag: 'mark[data-comment-anchor]' }],
  renderHTML: ({ HTMLAttributes }) => ['mark', mergeAttributes(HTMLAttributes, { class: 'comment-highlight' }), 0],
});

export async function openSharedEditor({ element, html, client, documentId, userId, userName, local=false, onUpdate, onPresence }) {
  await closeSharedEditor();
  const ydoc = new Y.Doc();
  const awareness = new Awareness(ydoc);
  const color = `hsl(${Math.abs(hash(userId)) % 360} 72% 58%)`;
  const editor = new Editor({
    element,
    extensions: [
      StarterKit.configure({ history: false }),
      Image.configure({ inline: false, allowBase64: true }),
      Link.configure({ openOnClick: false }),
      PassageMark,
      CommentMark,
      Collaboration.configure({ document: ydoc }),
      CollaborationCursor.configure({
        provider: { awareness },
        user: { name: userName || 'Staff', color },
      }),
    ],
    editorProps: { attributes: { class: 'tiptap-content', spellcheck: 'false' } },
    onUpdate: ({ editor: instance }) => onUpdate?.(instance.getHTML()),
  });

  let provider;
  try {
    const options={documentId,userId,userName,ydoc,awareness,seed:async()=>{editor.commands.setContent(html||'<p></p>',false)},onStatus:(status)=>window.dispatchEvent(new CustomEvent('aleia:shared-status',{detail:{status}})),onError:(error)=>window.dispatchEvent(new CustomEvent('aleia:shared-failure',{detail:{message:error.message}}))};
    provider = local ? await connectLocalDocument(options) : await connectAleiaDocument({client,...options});
  } catch (error) {
    editor.destroy();
    awareness.destroy();
    ydoc.destroy();
    throw error;
  }

  provider.channel.on('presence', { event: 'sync' }, () => {
    const users = Object.values(provider.channel.presenceState()).flat().map((p) => p.user).filter(Boolean);
    onPresence?.(users);
  });
  await provider.channel.track({ user: { id: userId, name: userName || 'Staff', color } });
  current = { editor, provider, ydoc, awareness };
  return editor;
}

export async function closeSharedEditor() {
  if (!current) return;
  const { editor, provider, ydoc, awareness } = current;
  current = null;
  editor.destroy();
  await provider.close();
  awareness.destroy();
  ydoc.destroy();
}

function hash(value) {
  let result = 0;
  for (const char of value) result = (result * 31 + char.charCodeAt(0)) | 0;
  return result;
}

window.AleiaSharedEditor = { open: openSharedEditor, close: closeSharedEditor };

window.addEventListener('aleia:shared-open', async (event) => {
  const { element, html, client, documentId, userId, userName, local } = event.detail || {};
  try {
    const editor = await openSharedEditor({
      element, html, client, documentId, userId, userName, local,
      onUpdate: (body) => window.dispatchEvent(new CustomEvent('aleia:shared-update', { detail: { body } })),
      onPresence: (users) => window.dispatchEvent(new CustomEvent('aleia:shared-presence', { detail: { users } })),
    });
    window.dispatchEvent(new CustomEvent('aleia:shared-ready', { detail: { editor } }));
  } catch (error) {
    window.dispatchEvent(new CustomEvent('aleia:shared-error', { detail: { message: error.message } }));
  }
});

window.addEventListener('aleia:shared-close', () => {
  closeSharedEditor().then(() => window.dispatchEvent(new Event('aleia:shared-closed')));
});
