import { getAudioCtx, setPanSplit, setRedundancyAudioActive } from '../audio/engine.js';
import { createJumpQueue } from '../audio/redundancy.js';
import { jumpTo, play, stopAll } from '../audio/transport.js';
import { getAuthToken } from '../services/auth.js';
import { state } from '../state/store.js';
import { renderQrSvg, scanQrCode } from './qr.js';

function getSongId(song) {
  return String(song.id || song.folderId || song.title || '');
}

async function computeSongFingerprint(song) {
  const songId = getSongId(song);
  const bpm = Math.round(Number(state.bpm || song.bpm || 120) * 100) / 100;
  const transpose = Number(state.transposeSemitones || 0);
  const sections = (song.sections || []).map(({ name, len }) => [
    String(name || ''),
    Number(len || 0),
  ]);
  const manifest = [songId, bpm, transpose, sections];
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(manifest)));
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('');
}

function parseRoomCode(raw) {
  const clean = String(raw || '').trim();
  const match = clean.match(/PULSO:AB:([a-zA-Z0-9]+)/i);
  return (match ? match[1] : clean).toLowerCase();
}

export function initializeRedundancy() {
  const button = document.getElementById('btnRedundancy');
  const panel = document.getElementById('redundancyPanel');
  const status = panel.querySelector('[role=status]');
  const audioStateEl = panel.querySelector('[data-audio-state]');
  const codeInput = panel.querySelector('input[type=text]');
  const sectionInput = panel.querySelector('select');
  const qrBox = panel.querySelector('[data-qr]');
  const qrVideo = panel.querySelector('[data-qr-video]');
  const autoFailoverCheck = panel.querySelector('[data-autofailover]');
  const startButton = panel.querySelector('[data-action=start]');
  const stopButton = panel.querySelector('[data-action=stop]');
  const takeoverButton = panel.querySelector('[data-action=takeover]');
  const jumpButton = panel.querySelector('[data-action=jump]');
  const panRow = document.getElementById('panSplitRow');
  const panSwitch = document.getElementById('panSplitSwitch');

  let session = null;
  let stopScanner = null;

  function syncPanUI() {
    const enabled = localStorage.getItem('pulso_pan_split') === '1';
    state.panSplit = enabled;
    setPanSplit(enabled);
    panSwitch?.classList.toggle('on', enabled);
    panRow?.setAttribute('aria-pressed', enabled ? 'true' : 'false');
  }

  if (panRow) {
    syncPanUI();
    const togglePan = () => {
      const next = !(state.panSplit === true);
      setPanSplit(next);
      panSwitch?.classList.toggle('on', next);
      panRow.setAttribute('aria-pressed', next ? 'true' : 'false');
    };
    panRow.addEventListener('click', togglePan);
    panRow.addEventListener('keydown', event => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        togglePan();
      }
    });
  }

  function closeScanner() {
    if (stopScanner) {
      stopScanner();
      stopScanner = null;
    }
    qrVideo.style.display = 'none';
  }

  function updateHeaderBadge(data) {
    if (!session || !data) {
      button.textContent = 'A/B';
      button.classList.remove('btn-amber');
      return;
    }
    button.textContent = data.isAudioActive ? 'A/B · ACTIVO' : 'A/B · RESPALDO';
    button.classList.toggle('btn-amber', Boolean(data.isAudioActive));
  }

  async function request(current, action, extra = {}) {
    const sent = performance.now();
    const response = await fetch('/api/redundancy', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + getAuthToken() },
      body: JSON.stringify({
        action,
        code: current.code,
        device: current.device,
        fingerprint: current.fingerprint,
        songId: current.songId,
        ...extra,
      }),
    });
    if (response.status === 404 && !response.headers.get('content-type')?.includes('json')) {
      throw new Error('Reinicia el servidor de PULSO para activar el modo A/B.');
    }
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || 'Error de redundancia');
    const received = performance.now();
    const roundTrip = received - sent;
    if (roundTrip < current.bestRtt) {
      current.bestRtt = roundTrip;
      current.offset = data.now - (sent + received) / 2;
    }
    return data;
  }

  const localTime = (current, serverTime) => serverTime - current.offset;

  async function receive(current, data) {
    if (session !== current) return;

    // Si cambió la canción localmente y este equipo es el activo, actualizar la sala
    if (state.SONG && state.SONG !== current.song && data.isAudioActive) {
      const nextFingerprint = await computeSongFingerprint(state.SONG);
      current.song = state.SONG;
      current.songId = getSongId(state.SONG);
      current.sections = state.SONG.sections || [];
      current.bpm = state.bpm;
      current.transpose = state.transposeSemitones;
      current.fingerprint = nextFingerprint;
      current.tickMs = state.stepSec() * 1000;
      populateSections(current.sections);
      await request(current, 'song', { songId: current.songId, fingerprint: nextFingerprint });
      return;
    }

    // Control de ganancia maestra silenciosa (standby vs active)
    setRedundancyAudioActive(Boolean(data.isAudioActive));
    updateHeaderBadge(data);

    codeInput.value = current.code.toUpperCase();
    qrBox.innerHTML = renderQrSvg(`PULSO:AB:${current.code.toUpperCase()}`);
    qrBox.style.display = 'flex';
    autoFailoverCheck.checked = Boolean(data.autoFailover);

    const roleLabel = data.primary ? 'Principal' : 'Respaldo';
    const linkLabel = data.connected ? 'vinculado' : 'esperando respaldo';
    status.textContent = `${roleLabel} · ${linkLabel}`;
    audioStateEl.textContent = data.isAudioActive
      ? '🔊 SALIDA ACTIVA (sonando en PA y audífonos)'
      : '🔇 RESPALDO SILENCIOSO (reproduciendo sin salida)';
    audioStateEl.style.color = data.isAudioActive ? '#10b981' : '#f59e0b';

    const canControl = Boolean(data.isAudioActive);
    startButton.disabled = !canControl || !data.connected || Boolean(data.playing);
    stopButton.disabled = !canControl || !data.playing;
    takeoverButton.disabled = !data.connected;
    jumpButton.disabled = !canControl || !data.connected || !state.isPlaying || !data.start || data.now < data.start;

    if (data.epoch !== current.epoch) {
      current.epoch = data.epoch;
      current.start = null;
      current.lastJumpSeq = 0;
      clearTimeout(current.jumpTimer);
      current.queue = createJumpQueue({ sessionId: current.code, showHash: current.fingerprint });
      current.queue.match(current.queue.hello);
    }

    if (!data.playing && state.isPlaying && current.wasPlaying) {
      stopAll();
    }
    current.wasPlaying = Boolean(data.playing);

    if (data.playing && data.start && !current.start) {
      current.start = data.start;
      current.startLocal = localTime(current, data.start);
      if (!state.isPlaying) {
        const delaySec = Math.max(0, (current.startLocal - performance.now()) / 1000);
        await play({ at: state.ctx.currentTime + delaySec, fromBeginning: true });
      }
    }

    if (data.jump && data.jump.seq > current.lastJumpSeq && (canControl || data.ack || !data.isAudioActive)) {
      const jump = data.jump;
      if (!data.isAudioActive && !data.ack) {
        await request(current, 'ack', { seq: jump.seq });
      }
      if (canControl || data.ack) {
        const elapsed = Math.max(0, Math.floor((performance.now() - current.startLocal) / current.tickMs));
        current.queue.advance(elapsed);
        const accepted = current.queue.receive(jump);
        const section = current.sections[Number(jump.sectionId)];
        if (accepted.ok && section && jump.songId === current.songId) {
          current.lastJumpSeq = jump.seq;
          const target = current.startLocal + jump.executeAt * current.tickMs;
          clearTimeout(current.jumpTimer);
          current.jumpTimer = setTimeout(() => {
            const [due] = current.queue.advance(jump.executeAt);
            if (due && session === current && state.SONG === current.song && state.isPlaying) {
              jumpTo(section.bar * 16);
            }
          }, Math.max(0, target - performance.now()));
        }
      }
    }

    if (data.jump && data.jump.seq === current.lastJumpSeq) {
      status.textContent += ` · salto #${data.jump.seq} programado`;
    }
  }

  function populateSections(sections) {
    sectionInput.replaceChildren(...sections.map((section, index) => {
      const option = document.createElement('option');
      option.value = String(index);
      option.textContent = section.name;
      return option;
    }));
  }

  async function poll(current) {
    if (session !== current) return;
    try {
      await receive(current, await request(current, 'poll'));
    } catch (error) {
      status.textContent = error.message;
    }
    if (session === current) current.pollTimer = setTimeout(() => poll(current), 250);
  }

  function leave() {
    closeScanner();
    if (session) {
      clearTimeout(session.pollTimer);
      clearTimeout(session.jumpTimer);
      session = null;
    }
    setRedundancyAudioActive(true);
    updateHeaderBadge(null);
    qrBox.style.display = 'none';
    qrBox.innerHTML = '';
    audioStateEl.textContent = '';
    startButton.disabled = stopButton.disabled = takeoverButton.disabled = jumpButton.disabled = true;
  }

  async function pair(action, forcedCode = '') {
    if (!state.SONG || state.audioLoading || state.isPlaying || !Object.keys(state.REAL_STEM_BUFFERS).length) {
      throw new Error('Carga una canción y detén el audio en ambos equipos antes de vincular.');
    }
    const ctx = getAudioCtx();
    await ctx.resume();
    if (ctx.state !== 'running') throw new Error('No se pudo activar el audio.');

    const song = state.SONG;
    const songId = getSongId(song);
    const sections = song.sections || [];
    if (!sections.length) throw new Error('La canción no tiene secciones en Arranger.');
    const fingerprint = await computeSongFingerprint(song);

    const current = {
      song,
      songId,
      sections,
      fingerprint,
      bpm: state.bpm,
      transpose: state.transposeSemitones,
      device: crypto.randomUUID(),
      code: parseRoomCode(forcedCode || codeInput.value),
      bestRtt: Number.POSITIVE_INFINITY,
      tickMs: state.stepSec() * 1000,
      epoch: 0,
      lastJumpSeq: 0,
      wasPlaying: false,
    };

    const data = await request(current, action);
    leave();
    current.code = data.code;
    current.queue = createJumpQueue({ sessionId: data.code, showHash: fingerprint });
    current.queue.match(current.queue.hello);
    populateSections(sections);
    session = current;
    await receive(current, data);
    poll(current);
  }

  button.addEventListener('click', () => panel.showModal());
  panel.addEventListener('close', closeScanner);

  autoFailoverCheck.addEventListener('change', async () => {
    if (!session) return;
    try {
      await receive(session, await request(session, 'config', { autoFailover: autoFailoverCheck.checked }));
    } catch (error) {
      status.textContent = error.message;
    }
  });

  panel.addEventListener('click', async event => {
    const control = event.target.closest('[data-action]');
    if (!control) return;
    const { action } = control.dataset;
    control.disabled = true;
    try {
      if (action === 'create' || action === 'join') await pair(action);
      if (action === 'scan') {
        closeScanner();
        qrVideo.style.display = 'block';
        stopScanner = await scanQrCode(
          qrVideo,
          async raw => {
            closeScanner();
            const code = parseRoomCode(raw);
            codeInput.value = code.toUpperCase();
            try {
              await pair('join', code);
            } catch (err) {
              status.textContent = err.message;
            }
          },
          msg => {
            closeScanner();
            status.textContent = msg;
          },
        );
      }
      if (action === 'leave') {
        leave();
        status.textContent = 'Sala desvinculada.';
      }
      const current = session;
      if (action === 'start' && current) {
        await receive(current, await request(current, 'start', { position16ths: 0 }));
      }
      if (action === 'stop' && current) {
        stopAll();
        await receive(current, await request(current, 'stop'));
      }
      if (action === 'takeover' && current) {
        await receive(current, await request(current, 'takeover'));
      }
      if (action === 'jump' && current) {
        const elapsed = performance.now() - current.startLocal;
        const executeAt = Math.ceil((elapsed + 3000) / (current.tickMs * 16)) * 16;
        await receive(current, await request(current, 'jump', {
          tickMs: current.tickMs,
          command: { executeAt, songId: current.songId, sectionId: sectionInput.value },
        }));
      }
    } catch (error) {
      status.textContent = error.message;
    } finally {
      if (['create', 'join', 'scan', 'leave'].includes(action)) control.disabled = false;
    }
  });
}
