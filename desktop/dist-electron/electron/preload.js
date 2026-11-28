"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const electron_1 = require("electron");
// 只向渲染进程暴露经过限定的系统能力，避免直接启用 Node 集成。
electron_1.contextBridge.exposeInMainWorld('koreNext', {
    openExternal: (url) => electron_1.ipcRenderer.invoke('open-external', url),
    notify: (title, body) => electron_1.ipcRenderer.invoke('notify', title, body),
    showApproval: () => electron_1.ipcRenderer.invoke('show-approval'),
    hideApproval: () => electron_1.ipcRenderer.invoke('hide-approval'),
});
