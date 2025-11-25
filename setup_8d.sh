#!/usr/bin/env bash
# setup_8d.sh
# Create the 8D project files, initialize git, optionally create/push to GitHub, optionally produce a zip.
# Usage:
#   ./setup_8d.sh                -> create folder "8D" and files, init git (no remote)
#   ./setup_8d.sh --zip          -> create 8D.zip after creating files
#   ./setup_8d.sh --repo owner/8D --push
#   ./setup_8d.sh --repo owner/8D --gh-create --push
# Requirements:
#   bash, git, cat, mkdir, chmod, zip (optional)
#   gh (optional) - GitHub CLI, for automatic repo creation
set -euo pipefail

PRINT_HELP=0
DO_ZIP=0
GIT_REPO=""
GH_CREATE=0
DO_PUSH=0
DO_INSTALL=0

while [[ $# -gt 0 ]]; do
  case $1 in
    --zip) DO_ZIP=1; shift;;
    --repo) GIT_REPO="$2"; shift 2;;
    --gh-create) GH_CREATE=1; shift;;
    --push) DO_PUSH=1; shift;;
    --install) DO_INSTALL=1; shift;;
    -h|--help) PRINT_HELP=1; shift;;
    *) echo "Unknown arg: $1"; exit 1;;
  esac
done

if [[ $PRINT_HELP -eq 1 ]]; then
  sed -n '1,200p' "$0"
  exit 0
fi

TARGET_DIR="8D"
if [[ -d "$TARGET_DIR" ]]; then
  echo "Directory '$TARGET_DIR' already exists. Please remove or run from a different directory."
  exit 1
fi

mkdir -p "$TARGET_DIR/public"

echo "Creating project in ./$TARGET_DIR ..."

# package.json
cat > "$TARGET_DIR/package.json" <<'EOF'
{
  "name": "8d-game",
  "version": "0.1.0",
  "description": "8D — 3D sphere multiplayer prototype",
  "main": "server.js",
  "scripts": {
    "start": "node server.js",
    "start:dev": "nodemon server.js"
  },
  "author": "ardentcandle116",
  "license": "MIT",
  "dependencies": {
    "express": "^4.18.2",
    "socket.io": "^4.8.1"
  },
  "devDependencies": {
    "nodemon": "^3.0.1"
  }
}
EOF

# server.js
cat > "$TARGET_DIR/server.js" <<'EOF'
// server.js - updated to expose a /config endpoint for WebRTC TURN credentials
const express = require('express');
const http = require('http');
const { Server } = require('socket.io');
const path = require('path');

const app = express();
const server = http.createServer(app);

// Allow same-origin socket.io connections; if you host client and server on same domain this is fine.
// If you plan to host client separately, replace '*' with your web origin.
const io = new Server(server, { cors: { origin: "*" } });

const PORT = process.env.PORT || 3000;

// Serve static client
app.use(express.static(path.join(__dirname, 'public')));

// Return iceServers config to client (reads env vars set on Render)
app.get('/config', (req, res) => {
  // Example env vars: TURN_URL, TURN_USER, TURN_PASS
  const iceServers = [
    { urls: ['stun:stun.l.google.com:19302'] }
  ];
  if (process.env.TURN_URL) {
    iceServers.push({
      urls: [ process.env.TURN_URL ],
      username: process.env.TURN_USER || '',
      credential: process.env.TURN_PASS || ''
    });
  }
  res.json({ iceServers });
});

// Player state
const players = new Map(); // socketId -> {id, x,y,z,rotY, vx, vz, color, name}

// Game constants
const TICK_RATE = 20; // server ticks per second
const DT = 1 / TICK_RATE;
const MAX_SPEED = 6; // units / sec

function createPlayer(id) {
  return {
    id,
    x: (Math.random() - 0.5) * 40,
    y: 1,
    z: (Math.random() - 0.5) * 40,
    vx: 0,
    vz: 0,
    rotY: 0,
    color: '#' + Math.floor(Math.random()*16777215).toString(16),
    name: `Player_${id.substring(0,4)}`
  };
}

io.on('connection', (socket) => {
  console.log('conn', socket.id);
  const p = createPlayer(socket.id);
  players.set(socket.id, p);

  socket.emit('init', { id: socket.id, players: Array.from(players.values()) });
  socket.broadcast.emit('playerJoined', p);

  socket.on('input', (input) => {
    const player = players.get(socket.id);
    if (!player) return;
    const speed = MAX_SPEED;
    player.vx = input.x * speed;
    player.vz = -input.y * speed;
  });

  socket.on('signal', ({to, data}) => {
    if (io.sockets.sockets.get(to)) {
      io.to(to).emit('signal', { from: socket.id, data });
    }
  });

  socket.on('disconnect', () => {
    players.delete(socket.id);
    socket.broadcast.emit('playerLeft', socket.id);
    console.log('disconnect', socket.id);
  });
});

setInterval(() => {
  for (const p of players.values()) {
    p.x += p.vx * DT;
    p.z += p.vz * DT;
    p.vx *= 0.98;
    p.vz *= 0.98;
  }

  const snapshot = Array.from(players.values()).map((pl) => ({
    id: pl.id, x: pl.x, y: pl.y, z: pl.z, rotY: pl.rotY, color: pl.color, name: pl.name
  }));
  io.emit('snapshot', snapshot);

  const radius = 8.0;
  for (const [id, p] of players) {
    const nearby = [];
    for (const [id2, p2] of players) {
      if (id === id2) continue;
      const dx = p2.x - p.x;
      const dz = p2.z - p.z;
      if (dx*dx + dz*dz <= radius*radius) nearby.push(id2);
    }
    io.to(id).emit('nearby', nearby);
  }
}, 1000 / TICK_RATE);

server.listen(PORT, () => {
  console.log(`8D server running on http://localhost:${PORT}`);
});
EOF

# Dockerfile
cat > "$TARGET_DIR/Dockerfile" <<'EOF'
FROM node:20-alpine
WORKDIR /app
COPY package*.json ./
RUN npm ci --production
COPY . .
ENV PORT=8080
EXPOSE 8080
CMD ["node", "server.js"]
EOF

# README
cat > "$TARGET_DIR/README.md" <<'EOF'
# 8D — 3D Sphere Multiplayer (Prototype)

A prototype web/mobile multiplayer 3D game where each user controls a colored sphere on an infinite wireframe ground plane using a mobile joystick UI. Includes a circular context menu for the joystick and a starter implementation of proximity voice via WebRTC signaling.

Run locally
1. Install:
   npm install
2. Start:
   npm run start
3. Open http://localhost:3000/ on devices (mobile or desktop).
EOF

# .gitignore
cat > "$TARGET_DIR/.gitignore" <<'EOF'
node_modules/
.env
.DS_Store
8D.zip
EOF

# public/index.html
cat > "$TARGET_DIR/public/index.html" <<'EOF'
<!doctype html>
<html>
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
    <title>8D — prototype</title>
    <link rel="stylesheet" href="/styles.css" />
  </head>
  <body>
    <canvas id="c"></canvas>

    <!-- Joystick container -->
    <div id="ui">
      <div id="joystick">
        <div id="joystick-ring"></div>
        <div id="joystick-stick"></div>
      </div>

      <!-- Circular context menu (hidden by default) -->
      <div id="contextMenu" class="hidden" aria-hidden="true">
        <button class="ctx-btn" data-action="friends" title="Friends">👥</button>
        <button class="ctx-btn" data-action="dimensions" title="Dimensions">🔲</button>
        <button class="ctx-btn" data-action="avatar" title="Avatar Style">🙂</button>
        <button class="ctx-btn" data-action="chat" title="Chat">💬</button>
        <button class="ctx-btn" data-action="servers" title="Servers">🗺️</button>
        <button class="ctx-btn" data-action="voice" title="Voice settings">🔊</button>
      </div>
    </div>

    <script src="https://cdn.jsdelivr.net/npm/three@0.158.0/build/three.min.js"></script>
    <script src="https://cdn.jsdelivr.net/npm/three@0.158.0/examples/js/controls/OrbitControls.js"></script>
    <script src="/socket.io/socket.io.js"></script>
    <script src="/app.js"></script>
  </body>
</html>
EOF

# public/styles.css
cat > "$TARGET_DIR/public/styles.css" <<'EOF'
/* Basic styles for canvas & ui */
html,body { height:100%; margin:0; background:#0b0b0f; font-family:system-ui,Segoe UI,Roboto,Helvetica,Arial;}
canvas { display:block; width:100%; height:100vh; }

/* UI */
#ui { position: fixed; left: 10px; bottom: 10px; pointer-events: none; width: 220px; height:220px; }

/* Joystick */
#joystick { position:absolute; left:0; bottom:0; width:160px; height:160px; pointer-events: auto; touch-action:none; }
#joystick-ring {
  width:100%; height:100%;
  border-radius:50%;
  background: rgba(255,255,255,0.03);
  box-shadow: 0 0 0 3px rgba(255,255,255,0.06) inset;
  display:flex; align-items:center; justify-content:center;
}
#joystick-stick {
  position:absolute; left:50%; top:50%;
  width:48px; height:48px; transform:translate(-50%,-50%);
  background: white; border-radius:50%;
  box-shadow: 0 6px 10px rgba(0,0,0,0.45);
}

/* Context circular menu */
#contextMenu {
  position:absolute; left:200px; bottom:60px; width:220px; height:220px; pointer-events:auto;
  display:grid; place-items:center;
}
#contextMenu.hidden { display:none; }
#contextMenu .ctx-btn {
  position:absolute; width:44px; height:44px; border-radius:50%; border:0; background:rgba(255,255,255,0.95);
  display:flex; align-items:center; justify-content:center; font-size:18px;
  box-shadow: 0 4px 12px rgba(0,0,0,0.3);
}

/* position the six buttons in a circle */
#contextMenu .ctx-btn:nth-child(1){ transform: translate(-50%, -120px); left:50%; top:50%; }
#contextMenu .ctx-btn:nth-child(2){ transform: translate(12px, -86px); left:50%; top:50%; }
#contextMenu .ctx-btn:nth-child(3){ transform: translate(52px, -8px); left:50%; top:50%; }
#contextMenu .ctx-btn:nth-child(4){ transform: translate(12px, 70px); left:50%; top:50%; }
#contextMenu .ctx-btn:nth-child(5){ transform: translate(-52px, -8px); left:50%; top:50%; }
#contextMenu .ctx-btn:nth-child(6){ transform: translate(-12px, -86px); left:50%; top:50%; }

/* small responsive tweaks */
@media (max-width:420px) {
  #ui { width:160px; height:160px; }
  #joystick { width:120px; height:120px; }
  #joystick-stick { width:38px; height:38px;}
}
EOF

# public/app.js
cat > "$TARGET_DIR/public/app.js" <<'EOF'
// Client: Three.js + joystick + Socket.IO + basic WebRTC signaling for proximity voice
(() => {
  const socket = io();

  // load iceServers from server
  let ICE_SERVERS = [{ urls: ['stun:stun.l.google.com:19302'] }];
  fetch('/config').then(r => r.json()).then(cfg => {
    if (cfg && cfg.iceServers) ICE_SERVERS = cfg.iceServers;
  }).catch(()=>{});

  // Three.js scene
  const canvas = document.getElementById('c');
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true });
  renderer.setSize(window.innerWidth, window.innerHeight);
  renderer.setPixelRatio(window.devicePixelRatio || 1);

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x0b0b0f);

  const camera = new THREE.PerspectiveCamera(60, window.innerWidth / window.innerHeight, 0.1, 1000);
  camera.position.set(0, 8, 14);

  // lights
  const hemi = new THREE.HemisphereLight(0xffffff, 0x444444, 0.8);
  scene.add(hemi);
  const dir = new THREE.DirectionalLight(0xffffff, 0.4);
  dir.position.set(5, 10, 2);
  scene.add(dir);

  // infinite-looking wireframe grid
  const grid = new THREE.GridHelper(100, 100, 0x2f2f2f, 0x2f2f2f);
  grid.rotation.x = Math.PI / 2;
  scene.add(grid);

  const players = new Map();
  let myId = null;
  const local = { x:0,y:1,z:0, color:'#ffffff' };

  function makeSphereMesh(color=0xffffff) {
    const geo = new THREE.SphereGeometry(1, 32, 32);
    const mat = new THREE.MeshStandardMaterial({ color, roughness: 0.5, metalness: 0.1 });
    const mesh = new THREE.Mesh(geo, mat);
    const ringGeo = new THREE.TorusGeometry(1.2, 0.05, 8, 64);
    const ringMat = new THREE.MeshBasicMaterial({ color: 0xffffff, transparent:true, opacity:0.06 });
    const ring = new THREE.Mesh(ringGeo, ringMat);
    ring.rotation.x = Math.PI/2;
    mesh.add(ring);
    return mesh;
  }

  function ensurePlayer(p) {
    if (!players.has(p.id)) {
      const mesh = makeSphereMesh(new THREE.Color(p.color));
      mesh.position.set(p.x,p.y,p.z);
      scene.add(mesh);
      players.set(p.id, { mesh, name: p.name });
    }
    const obj = players.get(p.id);
    obj.mesh.position.set(p.x,p.y,p.z);
  }

  // joystick UI
  const stick = document.getElementById('joystick-stick');
  const joystick = document.getElementById('joystick');
  const ctxMenu = document.getElementById('contextMenu');
  const JOY_RADIUS = 60;

  let dragging = false;
  let origin = { x:0,y:0 };
  let inputVec = { x:0,y:0 };

  function showContextMenu(show) {
    if (show) ctxMenu.classList.remove('hidden');
    else ctxMenu.classList.add('hidden');
  }

  function setStickPos(x, y) {
    stick.style.transform = `translate(${x}px, ${y}px)`;
  }

  function resetStick() {
    inputVec = { x:0, y:0 };
    setStickPos(0,0);
    socket.emit('input', inputVec);
  }

  function handleDown(e) {
    e.preventDefault();
    dragging = true;
    origin = getEventPoint(e);
    if (e.type === 'mousedown' || e.type === 'touchstart') {
      showContextMenu(!ctxMenu.classList.contains('hidden'));
    }
  }

  function getEventPoint(e) {
    if (e.touches && e.touches[0]) {
      return {x: e.touches[0].clientX, y: e.touches[0].clientY};
    } else {
      return {x: e.clientX, y: e.clientY};
    }
  }

  function handleMove(e) {
    if (!dragging) return;
    e.preventDefault();
    const pt = getEventPoint(e);
    const rect = joystick.getBoundingClientRect();
    const cx = rect.left + rect.width/2;
    const cy = rect.top + rect.height/2;
    const rx = pt.x - cx;
    const ry = pt.y - cy;
    const dist = Math.sqrt(rx*rx + ry*ry);
    const clamped = Math.min(dist, JOY_RADIUS);
    const nx = (rx / (dist || 1)) * clamped;
    const ny = (ry / (dist || 1)) * clamped;
    setStickPos(nx, ny);
    inputVec.x = nx / JOY_RADIUS;
    inputVec.y = -ny / JOY_RADIUS;
    socket.emit('input', inputVec);
  }

  function handleUp(e) {
    dragging = false;
    resetStick();
  }

  joystick.addEventListener('mousedown', handleDown);
  window.addEventListener('mousemove', handleMove);
  window.addEventListener('mouseup', handleUp);

  joystick.addEventListener('touchstart', handleDown, {passive:false});
  window.addEventListener('touchmove', handleMove, {passive:false});
  window.addEventListener('touchend', handleUp);

  document.querySelectorAll('#contextMenu .ctx-btn').forEach(btn => {
    btn.addEventListener('click', (ev) => {
      const action = btn.dataset.action;
      alert('Clicked: ' + action + ' (implement UI for this)');
    });
  });

  socket.on('init', (data) => {
    myId = data.id;
    for (const p of data.players) {
      ensurePlayer(p);
    }
  });

  socket.on('playerJoined', (p) => {
    ensurePlayer(p);
  });

  socket.on('playerLeft', (id) => {
    const v = players.get(id);
    if (v) {
      scene.remove(v.mesh);
      players.delete(id);
    }
  });

  socket.on('snapshot', (arr) => {
    for (const p of arr) {
      if (p.id === myId) {
        local.x = p.x; local.y = p.y; local.z = p.z;
      }
      ensurePlayer(p);
    }
  });

  socket.on('nearby', (nearby) => {
    voiceManager.handleNearby(nearby);
  });

  function updateCamera() {
    const our = players.get(myId);
    let tx = local.x, tz = local.z;
    if (our) {
      tx = our.mesh.position.x;
      tz = our.mesh.position.z;
    }
    const camOffset = new THREE.Vector3(0, 8, 14);
    camera.position.lerp(new THREE.Vector3(tx + camOffset.x, camOffset.y, tz + camOffset.z), 0.08);
    camera.lookAt(tx, 0.8, tz);
    grid.position.set(Math.floor(tx/5)*5, 0, Math.floor(tz/5)*5);
  }

  function animate() {
    requestAnimationFrame(animate);
    updateCamera();
    renderer.setSize(window.innerWidth, window.innerHeight);
    renderer.render(scene, camera);
  }
  animate();

  const voiceManager = (function(){
    const pcs = new Map();
    const localStreamPromise = navigator.mediaDevices && navigator.mediaDevices.getUserMedia
      ? navigator.mediaDevices.getUserMedia({ audio: true, video: false }).catch(() => null)
      : Promise.resolve(null);

    let lastNearby = new Set();

    async function handleNearby(list) {
      const nextSet = new Set(list);
      for (const id of nextSet) {
        if (id === myId) continue;
        if (!pcs.has(id)) {
          await startPeer(id);
        }
      }
      for (const id of lastNearby) {
        if (!nextSet.has(id) && pcs.has(id)) {
          closePeer(id);
        }
      }
      lastNearby = nextSet;
    }

    async function startPeer(peerId) {
      const localStream = await localStreamPromise;
      if (!localStream) return;
      const pc = new RTCPeerConnection({ iceServers: ICE_SERVERS });
      pcs.set(peerId, pc);

      for (const track of localStream.getAudioTracks()) pc.addTrack(track, localStream);

      const audioEl = document.createElement('audio');
      audioEl.autoplay = true;
      audioEl.playsInline = true;

      pc.ontrack = (ev) => {
        audioEl.srcObject = ev.streams[0];
        audioEl.style.display = 'none';
        document.body.appendChild(audioEl);
      };

      pc.onicecandidate = (e) => {
        if (e.candidate) {
          socket.emit('signal', { to: peerId, data: { type: 'ice', candidate: e.candidate } });
        }
      };

      const offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      socket.emit('signal', { to: peerId, data: { type: 'offer', sdp: offer.sdp } });
    }

    function closePeer(peerId) {
      const pc = pcs.get(peerId);
      if (pc) {
        try { pc.close(); } catch(e){}
        pcs.delete(peerId);
      }
    }

    socket.on('signal', async ({ from, data }) => {
      let pc = pcs.get(from);
      const localStream = await localStreamPromise;
      if (!pc) {
        pc = new RTCPeerConnection({ iceServers: ICE_SERVERS });
        pcs.set(from, pc);
        if (localStream) {
          for (const t of localStream.getAudioTracks()) pc.addTrack(t, localStream);
        }
        const audioEl = document.createElement('audio');
        audioEl.autoplay = true;
        audioEl.playsInline = true;
        pc.ontrack = (ev) => {
          audioEl.srcObject = ev.streams[0];
          audioEl.style.display = 'none';
          document.body.appendChild(audioEl);
        };
        pc.onicecandidate = (e) => {
          if (e.candidate) {
            socket.emit('signal', { to: from, data: { type: 'ice', candidate: e.candidate } });
          }
        };
      }

      if (data.type === 'offer') {
        await pc.setRemoteDescription({ type: 'offer', sdp: data.sdp });
        const answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        socket.emit('signal', { to: from, data: { type: 'answer', sdp: answer.sdp } });
      } else if (data.type === 'answer') {
        await pc.setRemoteDescription({ type: 'answer', sdp: data.sdp });
      } else if (data.type === 'ice') {
        try {
          await pc.addIceCandidate(data.candidate);
        } catch (e) {
          console.warn('Failed addIce', e);
        }
      }
    });

    return { handleNearby, startPeer, closePeer };
  })();

})();
EOF

echo "Files written."

pushd "$TARGET_DIR" > /dev/null

echo "Initializing git repository..."
git init -q
git add .
git commit -m "Initial 8D prototype" -q
git branch -M main

# If requested, run npm install
if [[ $DO_INSTALL -eq 1 ]]; then
  if command -v npm >/dev/null 2>&1; then
    echo "Running npm install (this may take a moment)..."
    npm install
  else
    echo "npm not found: skipping npm install."
  fi
fi

# Handle GitHub repo creation / push
if [[ -n "$GIT_REPO" ]]; then
  if [[ $GH_CREATE -eq 1 ]]; then
    if command -v gh >/dev/null 2>&1; then
      echo "Creating GitHub repository via 'gh' CLI: $GIT_REPO"
      # gh repo create owner/repo --public --source=. --remote=origin --push
      gh repo create "$GIT_REPO" --public --source=. --remote=origin --push
    else
      echo "gh CLI not found. Cannot auto-create repo. You can create the repo in GitHub UI, then run the commands printed below to push."
    fi
  else
    # add remote and attempt push if requested
    REMOTE_URL_SSH="git@github.com:${GIT_REPO}.git"
    git remote add origin "$REMOTE_URL_SSH" || true
    if [[ $DO_PUSH -eq 1 ]]; then
      echo "Pushing to git remote origin (SSH): $REMOTE_URL_SSH"
      git push -u origin main
    else
      echo "Configured remote: $REMOTE_URL_SSH (not pushed). Use 'git push -u origin main' to push."
    fi
  fi
fi

# create zip if requested
if [[ $DO_ZIP -eq 1 ]]; then
  popd > /dev/null
  if command -v zip >/dev/null 2>&1; then
    echo "Creating 8D.zip..."
    zip -r "8D.zip" "$TARGET_DIR" > /dev/null
    echo "Saved 8D.zip in $(pwd)/8D.zip"
  else
    echo "zip command not found. You can create a zip manually: zip -r 8D.zip $TARGET_DIR"
  fi
else
  popd > /dev/null
fi

echo
echo "Done. Project created in: ./$TARGET_DIR"
if [[ -n "$GIT_REPO" && $GH_CREATE -eq 0 ]]; then
  echo "If you created the remote manually in GitHub, run:"
  echo "  cd $TARGET_DIR"
  echo "  git remote add origin git@github.com:$GIT_REPO.git"
  echo "  git push -u origin main"
fi
echo
echo "Next steps:"
echo " - (Optional) run 'cd $TARGET_DIR && npm install' to install dependencies locally."
echo " - (Optional) run 'npm start' to test locally: http://localhost:3000"
echo " - To deploy to Render: push this repo to GitHub and follow Render's 'New -> Web Service' flow (branch: main)."
EOF