const { app, BrowserWindow, ipcMain, dialog, shell } = require('electron');
const path = require('path');
const fs = require('fs');
const { spawn, exec } = require('child_process');

let mainWindow = null;
let wireproxyProcess = null;
let downloadQueue = [];
let activeDownloads = new Map();
let downloadHistory = [];

const SETTINGS_FILE = path.join(app.getPath('userData'), 'settings.json');
const HISTORY_FILE = path.join(app.getPath('userData'), 'download_history.json');

let settings = {
  downloadFolder: path.join(app.getPath('home'), 'Downloads'),
  wireguardConf: '',
  proxyMode: 'wireguard',
  downloadQuality: '1080p',
  maxConcurrent: 2
};

function loadSettings() {
  try {
    if (fs.existsSync(SETTINGS_FILE)) {
      const data = JSON.parse(fs.readFileSync(SETTINGS_FILE, 'utf8'));
      settings = { ...settings, ...data };
    }
  } catch (e) {}

  try {
    if (fs.existsSync(HISTORY_FILE)) {
      downloadHistory = JSON.parse(fs.readFileSync(HISTORY_FILE, 'utf8'));
    }
  } catch (e) {
    downloadHistory = [];
  }
}

function saveSettings() {
  try {
    fs.mkdirSync(app.getPath('userData'), { recursive: true });
    fs.writeFileSync(SETTINGS_FILE, JSON.stringify(settings, null, 2), 'utf8');
  } catch (e) {}
}

function saveHistory() {
  try {
    fs.mkdirSync(app.getPath('userData'), { recursive: true });
    fs.writeFileSync(HISTORY_FILE, JSON.stringify(downloadHistory, null, 2), 'utf8');
  } catch (e) {}
}

function scanWireguardConfigs() {
  const dirs = [
    path.join(app.getPath('home'), 'Downloads'),
    path.join(app.getPath('home'), 'Documents'),
    path.join(app.getPath('home'), 'Desktop'),
    __dirname
  ];
  const confs = [];
  const seenPaths = new Set();

  if (settings.wireguardConf && fs.existsSync(settings.wireguardConf)) {
    confs.push({
      name: path.basename(settings.wireguardConf),
      path: settings.wireguardConf
    });
    seenPaths.add(settings.wireguardConf);
  }

  for (const dir of dirs) {
    if (!fs.existsSync(dir)) continue;
    try {
      const files = fs.readdirSync(dir);
      for (const file of files) {
        if (file.toLowerCase().endsWith('.conf')) {
          const fullPath = path.join(dir, file);
          if (seenPaths.has(fullPath)) continue;
          try {
            const content = fs.readFileSync(fullPath, 'utf8');
            if (content.includes('[Interface]') && content.includes('[Peer]')) {
              confs.push({ name: file, path: fullPath });
              seenPaths.add(fullPath);
            }
          } catch (e) {}
        }
      }
    } catch (e) {}
  }
  return confs;
}

function ensureWireproxy(confPath) {
  return new Promise((resolve) => {
    if (!confPath || !fs.existsSync(confPath)) {
      return resolve({ success: false, error: 'Config file not found' });
    }

    try {
      const tempConf = '/tmp/lotus-wireproxy.conf';
      let content = fs.readFileSync(confPath, 'utf8');
      if (!content.includes('[Socks5]')) {
        content += '\n\n[Socks5]\nBindAddress = 127.0.0.1:1080\n';
      }
      fs.writeFileSync(tempConf, content, 'utf8');

      exec('pkill -f wireproxy || true', () => {
        setTimeout(() => {
          try {
            wireproxyProcess = spawn('/opt/homebrew/bin/wireproxy', ['-c', tempConf], {
              detached: true,
              stdio: 'ignore'
            });
            wireproxyProcess.unref();

            setTimeout(() => {
              checkProxyStatus('wireguard').then(resolve);
            }, 1800);
          } catch (err) {
            resolve({ success: false, error: err.message });
          }
        }, 300);
      });
    } catch (err) {
      resolve({ success: false, error: err.message });
    }
  });
}

function checkProxyStatus(mode) {
  return new Promise((resolve) => {
    let port = 1080;
    if (mode === 'tor') port = 9050;
    if (mode === 'none') {
      exec('curl -s -m 5 https://api.ipify.org', (err, stdout) => {
        if (err || !stdout.trim()) {
          resolve({ active: true, ip: 'Direct ISP', isVpn: false });
        } else {
          resolve({ active: true, ip: stdout.trim(), isVpn: false });
        }
      });
      return;
    }

    exec(`curl -s -m 8 --socks5-hostname 127.0.0.1:${port} https://api.ipify.org`, (err, stdout) => {
      if (err || !stdout.trim()) {
        resolve({ active: false, error: 'Proxy not responding on port ' + port, ip: null, mode });
      } else {
        const ip = stdout.trim();
        resolve({ active: true, ip: ip, port: port, mode: mode });
      }
    });
  });
}

function processDownloadQueue() {
  const runningCount = activeDownloads.size;
  const max = settings.maxConcurrent || 2;
  if (runningCount >= max) return;

  const nextTask = downloadQueue.find(t => t.status === 'queued');
  if (!nextTask) return;

  nextTask.status = 'downloading';
  broadcastTaskUpdate(nextTask);

  const outDir = settings.downloadFolder;
  if (!fs.existsSync(outDir)) {
    try { fs.mkdirSync(outDir, { recursive: true }); } catch (e) {}
  }

  const args = ['--newline', '--no-mtime'];
  if (settings.proxyMode === 'wireguard') {
    args.push('--proxy', 'socks5://127.0.0.1:1080');
  } else if (settings.proxyMode === 'tor') {
    args.push('--proxy', 'socks5://127.0.0.1:9050');
  }

  args.push('-N', '16');

  if (settings.downloadQuality === '720p') {
    args.push('-f', 'bestvideo[height<=720]+bestaudio/best[height<=720]/best');
  } else if (settings.downloadQuality === 'best') {
    args.push('-f', 'bestvideo+bestaudio/best');
  } else {
    args.push('-f', 'bestvideo[height<=1080]+bestaudio/best[height<=1080]/best');
  }

  args.push('-P', outDir);
  args.push('-o', '%(title)s [%(id)s].%(ext)s');
  args.push(nextTask.url);

  const proc = spawn('/opt/homebrew/bin/yt-dlp', args);
  activeDownloads.set(nextTask.id, proc);

  const progressRegex = /\[download\]\s+(\d+\.?\d*)%\s+of\s+~?\s*(\S+)\s+at\s+(\S+)\s+ETA\s+(\S+)/;
  const destRegex = /\[download\]\s+Destination:\s*(.+)/;
  const alreadyRegex = /\[download\]\s+(.+)\s+has already been downloaded/;

  proc.stdout.on('data', (data) => {
    const lines = data.toString().split('\n');
    for (const line of lines) {
      const pMatch = line.match(progressRegex);
      if (pMatch) {
        nextTask.percent = parseFloat(pMatch[1]);
        nextTask.totalSize = pMatch[2];
        nextTask.speed = pMatch[3];
        nextTask.eta = pMatch[4];
        broadcastTaskUpdate(nextTask);
      }

      const dMatch = line.match(destRegex);
      if (dMatch) {
        nextTask.savedPath = dMatch[1].trim();
        nextTask.filename = path.basename(nextTask.savedPath);
        broadcastTaskUpdate(nextTask);
      }

      const aMatch = line.match(alreadyRegex);
      if (aMatch) {
        nextTask.savedPath = aMatch[1].trim();
        nextTask.filename = path.basename(nextTask.savedPath);
        nextTask.percent = 100;
        nextTask.status = 'completed';
        broadcastTaskUpdate(nextTask);
      }

      if (line.includes('[info]') && line.includes('Downloading 1 format(s):')) {
        const titleMatch = line.match(/\[info\]\s+([^:]+):/);
        if (titleMatch && !nextTask.title) {
          nextTask.title = titleMatch[1];
          broadcastTaskUpdate(nextTask);
        }
      }
    }
  });

  proc.stderr.on('data', (data) => {
    nextTask.lastError = data.toString().slice(-250);
  });

  proc.on('close', (code) => {
    activeDownloads.delete(nextTask.id);

    if (code === 0) {
      nextTask.percent = 100;
      nextTask.status = 'completed';
      nextTask.completedAt = new Date().toISOString();

      downloadHistory.unshift({
        id: nextTask.id,
        url: nextTask.url,
        title: nextTask.title || nextTask.filename || nextTask.url,
        filename: nextTask.filename,
        savedPath: nextTask.savedPath,
        size: nextTask.totalSize || 'N/A',
        completedAt: nextTask.completedAt
      });
      saveHistory();

      // Duplicate prevention tracker log (matching user's 2025 trackers)
      try {
        const trackerFile = path.join(outDir, 'download_tracker.txt');
        const entry = `[${new Date().toLocaleString()}] ${nextTask.title || nextTask.filename} | ${nextTask.url}\n`;
        fs.appendFileSync(trackerFile, entry, 'utf8');
      } catch (e) {}

    } else if (nextTask.status !== 'cancelled') {
      nextTask.status = 'error';
      nextTask.error = nextTask.lastError || `Process exited with code ${code}`;
    }

    broadcastTaskUpdate(nextTask);
    processDownloadQueue();
  });

  processDownloadQueue();
}

function broadcastTaskUpdate(task) {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('downloader-task-update', task);
  }
}

// IPC Handlers
ipcMain.handle('downloader-get-initial-state', async () => {
  const confs = scanWireguardConfigs();
  if (!settings.wireguardConf && confs.length > 0) {
    settings.wireguardConf = confs[0].path;
    saveSettings();
  }
  const mode = settings.proxyMode || 'wireguard';
  let status = await checkProxyStatus(mode);
  if ((!status || !status.active) && mode === 'wireguard' && settings.wireguardConf) {
    status = await ensureWireproxy(settings.wireguardConf);
  }
  return {
    settings: {
      downloadFolder: settings.downloadFolder,
      wireguardConf: settings.wireguardConf,
      proxyMode: mode,
      downloadQuality: settings.downloadQuality || '1080p',
      maxConcurrent: settings.maxConcurrent || 2
    },
    availableConfs: confs,
    proxyStatus: status,
    history: downloadHistory.slice(0, 50),
    activeQueue: downloadQueue
  };
});

ipcMain.handle('downloader-select-folder', async () => {
  const result = await dialog.showOpenDialog(mainWindow, {
    properties: ['openDirectory', 'createDirectory'],
    defaultPath: settings.downloadFolder
  });
  if (!result.canceled && result.filePaths.length > 0) {
    settings.downloadFolder = result.filePaths[0];
    saveSettings();
    return settings.downloadFolder;
  }
  return null;
});

ipcMain.handle('downloader-select-conf', async () => {
  const result = await dialog.showOpenDialog(mainWindow, {
    filters: [{ name: 'WireGuard Config', extensions: ['conf'] }],
    defaultPath: path.join(app.getPath('home'), 'Downloads')
  });
  if (!result.canceled && result.filePaths.length > 0) {
    settings.wireguardConf = result.filePaths[0];
    saveSettings();
    return settings.wireguardConf;
  }
  return null;
});

ipcMain.handle('downloader-switch-proxy', async (event, { mode, confPath }) => {
  settings.proxyMode = mode;
  if (confPath) settings.wireguardConf = confPath;
  saveSettings();

  if (mode === 'wireguard') {
    const res = await ensureWireproxy(settings.wireguardConf);
    return res;
  } else {
    exec('pkill -f wireproxy || true');
    const res = await checkProxyStatus(mode);
    return res;
  }
});

ipcMain.handle('downloader-queue-urls', (event, { urls, quality, folder }) => {
  if (folder) settings.downloadFolder = folder;
  if (quality) settings.downloadQuality = quality;
  saveSettings();

  const newTasks = [];
  for (const url of urls) {
    const cleanUrl = url.trim();
    if (!cleanUrl.startsWith('http')) continue;
    const task = {
      id: 'task_' + Date.now() + '_' + Math.random().toString(36).substr(2, 5),
      url: cleanUrl,
      title: cleanUrl,
      status: 'queued',
      percent: 0,
      speed: '0 KB/s',
      eta: '--:--',
      totalSize: 'Calculating...',
      filename: ''
    };
    downloadQueue.push(task);
    newTasks.push(task);
  }

  processDownloadQueue();
  return newTasks;
});

ipcMain.handle('downloader-cancel-task', (event, taskId) => {
  const task = downloadQueue.find(t => t.id === taskId);
  if (task) {
    task.status = 'cancelled';
    const proc = activeDownloads.get(taskId);
    if (proc) {
      proc.kill('SIGTERM');
      activeDownloads.delete(taskId);
    }
    broadcastTaskUpdate(task);
    processDownloadQueue();
  }
});

ipcMain.handle('downloader-clear-history', () => {
  downloadHistory = [];
  saveHistory();
  return true;
});

ipcMain.handle('downloader-open-path', (event, targetPath) => {
  if (targetPath && fs.existsSync(targetPath)) {
    shell.showItemInFolder(targetPath);
  } else if (settings.downloadFolder && fs.existsSync(settings.downloadFolder)) {
    shell.openPath(settings.downloadFolder);
  }
});

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 860,
    height: 740,
    minWidth: 700,
    minHeight: 550,
    title: 'Private Video Downloader',
    titleBarStyle: 'hiddenInset',
    vibrancy: 'under-window',
    visualEffectState: 'active',
    backgroundColor: '#0a090e',
    show: false,
    webPreferences: {
      nodeIntegration: true,
      contextIsolation: false
    }
  });

  mainWindow.loadFile('index.html');
  mainWindow.once('ready-to-show', () => {
    mainWindow.show();
  });

  mainWindow.on('closed', () => {
    mainWindow = null;
  });
}

app.whenReady().then(() => {
  app.setName('Private Video Downloader');
  const iconPath = path.join(__dirname, 'assets', 'app-icon-512.png');
  if (process.platform === 'darwin' && app.dock && fs.existsSync(iconPath)) {
    app.dock.setIcon(iconPath);
  }
  loadSettings();
  createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});
