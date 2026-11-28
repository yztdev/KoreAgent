"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const electron_1 = require("electron");
const node_path_1 = __importDefault(require("node:path"));
electron_1.app.setName('KoreAgent Next');
let approvalWindow = null;
function surfaceUrl(hash = '') {
    const developmentUrl = process.env.VITE_DEV_SERVER_URL || (!electron_1.app.isPackaged ? 'http://127.0.0.1:5173' : '');
    return developmentUrl ? `${developmentUrl}${hash}` : '';
}
function createWindow() {
    const win = new electron_1.BrowserWindow({
        width: 1440, height: 900, minWidth: 980, minHeight: 650, title: 'KoreAgent Next',
        backgroundColor: '#eef3f8',
        webPreferences: { preload: node_path_1.default.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false },
    });
    const developmentUrl = surfaceUrl();
    if (developmentUrl)
        win.loadURL(developmentUrl);
    else
        win.loadFile(node_path_1.default.join(__dirname, '../../dist/index.html'));
}
// 高风险桌面操作使用独立置顶窗口，避免审批提示被主窗口遮住。
function showApprovalWindow() {
    if (!approvalWindow) {
        approvalWindow = new electron_1.BrowserWindow({
            width: 430, height: 390, minWidth: 380, minHeight: 330,
            title: 'KoreAgent Next · 操作确认', alwaysOnTop: true, resizable: true,
            backgroundColor: '#f4f7fb', show: false,
            webPreferences: { preload: node_path_1.default.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false },
        });
        const url = surfaceUrl('#approval');
        if (url)
            void approvalWindow.loadURL(url);
        else
            void approvalWindow.loadFile(node_path_1.default.join(__dirname, '../../dist/index.html'), { hash: 'approval' });
        approvalWindow.on('closed', () => { approvalWindow = null; });
    }
    approvalWindow.show();
    approvalWindow.focus();
}
electron_1.app.whenReady().then(() => {
    electron_1.ipcMain.handle('open-external', (_e, url) => electron_1.shell.openExternal(url));
    electron_1.ipcMain.handle('notify', (_e, title, body) => new electron_1.Notification({ title, body }).show());
    electron_1.ipcMain.handle('show-approval', () => showApprovalWindow());
    electron_1.ipcMain.handle('hide-approval', () => approvalWindow?.hide());
    createWindow();
    electron_1.app.on('activate', () => { if (!electron_1.BrowserWindow.getAllWindows().length)
        createWindow(); });
});
electron_1.app.on('window-all-closed', () => { if (process.platform !== 'darwin')
    electron_1.app.quit(); });
