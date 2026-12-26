import DroppyKit
//
//  ThunderstormExtensionHostScript.swift
//  Droppy
//
//  The JavaScript side of Thunderstorm's extension runtime: Droppy's own
//  implementation of the `@raycast/api` module, written from its public
//  documentation, and a React renderer that turns a command's component tree
//  into plain objects.
//
//  One Node process runs one command. The command's compiled bundle is loaded
//  with `require`; `@raycast/api` resolves to the object below, `react` to
//  the copy the runtime installed next to it, and `@raycast/utils`, when the
//  bundle does not carry its own, to `ThunderstormExtensionUtilsScript`.
//  Every committed tree goes to Droppy as one line of JSON on stdout, which
//  Droppy draws natively (a view in the launcher, a menu bar command's menu
//  in the menu bar); Droppy answers on stdin with the events (a handler to
//  call, a request's result, a pop). A request whose answer streams (an AI
//  question, `AI.ask`) gets its pieces first, as `chunk` lines with its id,
//  and the command can call it off with a `cancel` line of its own (an
//  AbortSignal). Whatever the extension itself prints goes to stderr, and
//  so does the output of a child process it starts with inherited output,
//  so nothing it does can garble the protocol.
//
//  Kept as a Swift string so it ships inside the app binary with nothing to
//  add to the bundle; `ThunderstormExtensionRuntime` writes it next to the
//  installed runtime whenever its contents change.
//

enum ThunderstormExtensionHostScript {
    /// Bumped with every change below, so an installed copy is replaced.
    static let version = 5

    static let source = #"""
"use strict";
const fs = require("fs");
const path = require("path");
const util = require("util");
const crypto = require("crypto");
const Module = require("module");
const readline = require("readline");
const childProcess = require("child_process");
const EventEmitter = require("events");

const EXT_DIR = process.env.DROPPY_EXT_DIR;
const COMMAND = process.env.DROPPY_EXT_COMMAND;
const EXT_NAME = process.env.DROPPY_EXT_NAME || path.basename(EXT_DIR);
const SUPPORT_DIR = process.env.DROPPY_EXT_SUPPORT;
const MODULES_ROOT = path.join(process.env.DROPPY_EXT_MODULES, "node_modules");
const UTILS_PATH = process.env.DROPPY_EXT_UTILS;

// ---------------------------------------------------------------- output

const sleeper = new Int32Array(new SharedArrayBuffer(4));
function writeAll(fd, text) {
  const buffer = Buffer.from(text, "utf8");
  let offset = 0;
  while (offset < buffer.length) {
    try {
      offset += fs.writeSync(fd, buffer, offset, buffer.length - offset);
    } catch (error) {
      if (error && error.code === "EAGAIN") { Atomics.wait(sleeper, 0, 0, 2); continue; }
      return;
    }
  }
}
function send(message) { writeAll(1, JSON.stringify(message) + "\n"); }
function logLine(...args) { writeAll(2, util.format(...args) + "\n"); }

// The extension's own output never reaches the protocol channel.
for (const level of ["log", "info", "warn", "error", "debug", "trace"]) console[level] = logLine;
process.stdout.write = function (chunk, encoding, callback) {
  writeAll(2, typeof chunk === "string" ? chunk : Buffer.from(chunk).toString("utf8"));
  if (typeof encoding === "function") encoding(); else if (typeof callback === "function") callback();
  return true;
};

// Nor does a child process's: one started with inherited output writes to
// stderr instead of the protocol's stdout.
function guardStdio(options, forked) {
  if (!options || typeof options !== "object" || Array.isArray(options)) {
    return forked ? { stdio: ["inherit", 2, "inherit", "ipc"] } : options;
  }
  const stdio = options.stdio;
  if (stdio === undefined && forked && !options.silent) return Object.assign({}, options, { stdio: ["inherit", 2, "inherit", "ipc"] });
  if (stdio === "inherit") return Object.assign({}, options, { stdio: forked ? ["inherit", 2, "inherit", "ipc"] : ["inherit", 2, "inherit"] });
  if (Array.isArray(stdio) && (stdio[1] === "inherit" || stdio[1] === 1 || stdio[1] === process.stdout)) {
    const copy = stdio.slice(); copy[1] = 2;
    return Object.assign({}, options, { stdio: copy });
  }
  return options;
}
for (const name of ["spawn", "spawnSync", "execFileSync", "fork"]) {
  const original = childProcess[name];
  const forked = name === "fork";
  childProcess[name] = function (file, args, options, ...rest) {
    if (Array.isArray(args)) return original.call(this, file, args, guardStdio(options, forked), ...rest);
    if (args === undefined && forked) return original.call(this, file, [], guardStdio(undefined, true));
    return original.call(this, file, guardStdio(args, forked), options, ...rest);
  };
}
{
  const originalExecSync = childProcess.execSync;
  childProcess.execSync = function (command, options) { return originalExecSync.call(this, command, guardStdio(options, false)); };
}

function reportError(error, fatal) {
  const message = error && error.message ? error.message : String(error);
  const stack = error && error.stack ? String(error.stack) : "";
  send({ t: "error", message, stack, fatal: !!fatal });
}
process.on("uncaughtException", (error) => reportError(error, false));
process.on("unhandledRejection", (error) => reportError(error, false));

// ---------------------------------------------------------------- requests to Droppy

let nextRequestID = 1;
const pendingRequests = new Map();
function request(method, params) {
  const id = nextRequestID++;
  send({ t: "req", id, method, params: params === undefined ? null : params });
  return new Promise((resolve, reject) => pendingRequests.set(id, { resolve, reject }));
}

// A request whose answer arrives in pieces: each `chunk` line for its id
// goes to `onChunk`, then its `res` settles the promise as usual.
const streamListeners = new Map();
function streamingRequest(method, params, onChunk) {
  const id = nextRequestID++;
  streamListeners.set(id, onChunk);
  send({ t: "req", id, method, params: params === undefined ? null : params });
  return { id, promise: new Promise((resolve, reject) => pendingRequests.set(id, { resolve, reject })) };
}
// The command no longer wants the answer: Droppy stops working on it, and
// whatever still arrives for it is dropped.
function cancelRequest(id) {
  if (!pendingRequests.has(id)) return;
  pendingRequests.delete(id);
  streamListeners.delete(id);
  send({ t: "cancel", id });
}

// ---------------------------------------------------------------- modules

const React = require(path.join(MODULES_ROOT, "react"));
const Reconciler = require(path.join(MODULES_ROOT, "react-reconciler"));
const ReconcilerConstants = require(path.join(MODULES_ROOT, "react-reconciler", "constants"));
const h = React.createElement;

const originalResolve = Module._resolveFilename;
Module._resolveFilename = function (requestName, parent, isMain, options) {
  if (requestName === "react" || requestName.startsWith("react/") || requestName === "react-dom" || requestName === "scheduler") {
    return originalResolve.call(this, requestName, parent, isMain, { paths: [MODULES_ROOT] });
  }
  try {
    return originalResolve.call(this, requestName, parent, isMain, options);
  } catch (error) {
    // The common utilities, for a bundle that left them out.
    if (UTILS_PATH && (requestName === "@raycast/utils" || requestName.startsWith("@raycast/utils/"))) return UTILS_PATH;
    throw error;
  }
};
let api = null;
const originalLoad = Module._load;
Module._load = function (requestName) {
  if (requestName === "@raycast/api") return api;
  return originalLoad.apply(this, arguments);
};

// ---------------------------------------------------------------- launch state

let launch = { preferences: {}, arguments: {}, appearance: "dark", launchType: "userInitiated", mode: "view" };
let navigation = null;
let rendererStarted = false;

// ---------------------------------------------------------------- handlers

const functionIDs = new WeakMap();
let nextFunctionID = 1;
let liveHandlers = new Map();
let previousHandlers = new Map();
let collectingHandlers = new Map();
function handlerID(fn) {
  let id = functionIDs.get(fn);
  if (!id) { id = "f" + nextFunctionID++; functionIDs.set(fn, id); }
  collectingHandlers.set(id, fn);
  return id;
}
function findHandler(id) { return liveHandlers.get(id) || previousHandlers.get(id); }

function serializeValue(value) {
  if (value === undefined) return undefined;
  if (value === null) return null;
  if (typeof value === "function") return { $fn: handlerID(value) };
  if (value instanceof Date) return { $date: value.toISOString() };
  if (Array.isArray(value)) return value.map(serializeValue);
  if (typeof value === "object") {
    if (React.isValidElement(value)) return null;
    const out = {};
    for (const key of Object.keys(value)) {
      const serialized = serializeValue(value[key]);
      if (serialized !== undefined) out[key] = serialized;
    }
    return out;
  }
  if (typeof value === "bigint") return Number(value);
  return value;
}

function serializeNode(node) {
  if (node.type === "#text") return { type: "#text", props: { text: node.text }, children: [] };
  if (node.hidden) return null;
  const props = {};
  for (const key of Object.keys(node.props)) {
    if (key === "children") continue;
    const serialized = serializeValue(node.props[key]);
    if (serialized !== undefined) props[key] = serialized;
  }
  let children = node.children;
  // Only the screen on top of the stack is drawn; the ones under it stay
  // mounted, so popping back keeps their state.
  if (node.type === "navigation") children = children.length ? [children[children.length - 1]] : [];
  return { type: node.type, props, children: children.map(serializeNode).filter(Boolean) };
}

// ---------------------------------------------------------------- renderer

const container = { children: [] };
let renderScheduled = false;
function scheduleRender() {
  if (renderScheduled) return;
  renderScheduled = true;
  setImmediate(() => {
    renderScheduled = false;
    collectingHandlers = new Map();
    const tree = { type: "root", props: {}, children: container.children.map(serializeNode).filter(Boolean) };
    previousHandlers = liveHandlers;
    liveHandlers = collectingHandlers;
    send({ t: "render", tree });
  });
}

function removeFrom(list, child) {
  const index = list.indexOf(child);
  if (index >= 0) list.splice(index, 1);
}

const hostConfig = {
  supportsMutation: true,
  supportsPersistence: false,
  supportsHydration: false,
  isPrimaryRenderer: true,
  supportsMicrotasks: true,
  scheduleMicrotask: queueMicrotask,
  scheduleTimeout: setTimeout,
  cancelTimeout: clearTimeout,
  noTimeout: -1,
  getRootHostContext: () => ({}),
  getChildHostContext: (parent) => parent,
  getPublicInstance: (instance) => instance,
  createInstance: (type, props) => ({ type, props, children: [], hidden: false }),
  createTextInstance: (text) => ({ type: "#text", text, children: [] }),
  appendInitialChild: (parent, child) => { parent.children.push(child); },
  appendChild: (parent, child) => { removeFrom(parent.children, child); parent.children.push(child); },
  appendChildToContainer: (root, child) => { removeFrom(root.children, child); root.children.push(child); },
  insertBefore: (parent, child, before) => { removeFrom(parent.children, child); const i = parent.children.indexOf(before); parent.children.splice(i < 0 ? parent.children.length : i, 0, child); },
  insertInContainerBefore: (root, child, before) => { removeFrom(root.children, child); const i = root.children.indexOf(before); root.children.splice(i < 0 ? root.children.length : i, 0, child); },
  removeChild: (parent, child) => removeFrom(parent.children, child),
  removeChildFromContainer: (root, child) => removeFrom(root.children, child),
  finalizeInitialChildren: () => false,
  prepareUpdate: () => true,
  commitUpdate: (instance, payload, type, oldProps, newProps) => { instance.props = newProps; },
  commitTextUpdate: (instance, oldText, newText) => { instance.text = newText; },
  commitMount: () => {},
  shouldSetTextContent: () => false,
  resetTextContent: () => {},
  clearContainer: (root) => { root.children = []; },
  hideInstance: (instance) => { instance.hidden = true; },
  unhideInstance: (instance) => { instance.hidden = false; },
  hideTextInstance: (instance) => { instance.hidden = true; },
  unhideTextInstance: (instance) => { instance.hidden = false; },
  prepareForCommit: () => null,
  resetAfterCommit: () => scheduleRender(),
  preparePortalMount: () => {},
  getCurrentEventPriority: () => ReconcilerConstants.DefaultEventPriority,
  getInstanceFromNode: () => null,
  beforeActiveInstanceBlur: () => {},
  afterActiveInstanceBlur: () => {},
  prepareScopeUpdate: () => {},
  getInstanceFromScope: () => null,
  detachDeletedInstance: () => {},
};
const reconciler = Reconciler(hostConfig);

class ErrorBoundary extends React.Component {
  constructor(props) { super(props); this.state = { error: null }; }
  static getDerivedStateFromError(error) { return { error }; }
  componentDidCatch(error) { reportError(error, false); }
  render() {
    if (this.state.error) {
      const error = this.state.error;
      if (this.props.menuBar) {
        return h("menubar", { title: "⚠︎", tooltip: String(error && error.message ? error.message : error) });
      }
      return h("detail", { markdown: "## Something went wrong\n\n```\n" + String(error && error.stack ? error.stack : error) + "\n```" });
    }
    return this.props.children;
  }
}

// ---------------------------------------------------------------- navigation

const NavigationContext = React.createContext(null);
function NavigationRoot({ root }) {
  const [stack, setStack] = React.useState([root]);
  const value = React.useMemo(() => ({
    push: (element) => setStack((current) => current.concat([element])),
    pop: () => setStack((current) => (current.length > 1 ? current.slice(0, -1) : current)),
  }), []);
  navigation = value;
  return h(NavigationContext.Provider, { value },
    h("navigation", { depth: stack.length },
      stack.map((element, index) => h("screen", { key: "screen-" + index }, h(ErrorBoundary, null, h(React.Suspense, { fallback: SUSPENSE_FALLBACK }, element))))));
}
// Raycast commands may suspend (withAccessToken from @raycast/utils throws a
// promise while it fetches a token). Without a boundary React fails the whole
// render with minified error #426; Raycast shows a loading list instead.
const SUSPENSE_FALLBACK = h("list", { isLoading: true });
function useNavigation() {
  return React.useContext(NavigationContext) || { push: () => {}, pop: () => {} };
}

// ---------------------------------------------------------------- components

function slot(name, element) { return element ? h("slot", { name, key: "slot-" + name }, element) : null; }
function withSlots(type, slotNames) {
  return function Component(props) {
    const rest = {};
    const slots = [];
    for (const key of Object.keys(props)) {
      if (key === "children") continue;
      if (slotNames.indexOf(key) >= 0) slots.push(slot(key, props[key]));
      else rest[key] = props[key];
    }
    return h(type, rest, ...slots, props.children);
  };
}
function plain(type) { return function Component(props) { return h(type, props); }; }
// A form field's ref: focus() moves the keyboard to it, reset() puts its
// starting value back. Droppy owns both, by the field's id.
function field(type) {
  return React.forwardRef(function Field(props, ref) {
    const id = props.id;
    React.useImperativeHandle(ref, () => ({
      focus() { send({ t: "form-focus", id }); },
      reset() { send({ t: "form-reset", id }); },
    }), [id]);
    const rest = {};
    for (const key of Object.keys(props)) if (key !== "children") rest[key] = props[key];
    return h(type, rest, props.children);
  });
}

const Metadata = plain("metadata");
Metadata.Label = plain("metadata-label");
Metadata.Link = plain("metadata-link");
Metadata.Separator = plain("metadata-separator");
Metadata.TagList = plain("metadata-tag-list");
Metadata.TagList.Item = plain("metadata-tag");

const Dropdown = plain("dropdown");
Dropdown.Item = plain("dropdown-item");
Dropdown.Section = plain("dropdown-section");

const List = withSlots("list", ["actions", "searchBarAccessory"]);
List.Section = plain("list-section");
List.Item = withSlots("list-item", ["actions", "detail"]);
List.Item.Detail = withSlots("list-item-detail", ["metadata"]);
List.Item.Detail.Metadata = Metadata;
List.EmptyView = withSlots("list-empty-view", ["actions"]);
List.Dropdown = Dropdown;

const Grid = withSlots("grid", ["actions", "searchBarAccessory"]);
Grid.Section = plain("grid-section");
Grid.Item = withSlots("grid-item", ["actions"]);
Grid.EmptyView = withSlots("grid-empty-view", ["actions"]);
Grid.Dropdown = Dropdown;
Grid.Fit = { Contain: "contain", Fill: "fill" };
Grid.Inset = { Zero: "zero", Small: "small", Medium: "medium", Large: "large" };
Grid.ItemSize = { Small: "small", Medium: "medium", Large: "large" };

const Detail = withSlots("detail", ["actions", "metadata"]);
Detail.Metadata = Metadata;

const Form = withSlots("form", ["actions", "searchBarAccessory"]);
Form.TextField = field("form-textfield");
Form.PasswordField = field("form-password");
Form.TextArea = field("form-textarea");
Form.Checkbox = field("form-checkbox");
Form.DatePicker = field("form-datepicker");
Form.DatePicker.Type = { Date: "date", DateTime: "dateTime" };
Form.DatePicker.isFullDay = () => false;
Form.Dropdown = field("form-dropdown");
Form.Dropdown.Item = plain("dropdown-item");
Form.Dropdown.Section = plain("dropdown-section");
Form.TagPicker = field("form-tagpicker");
Form.TagPicker.Item = plain("tagpicker-item");
Form.FilePicker = field("form-filepicker");
Form.Description = plain("form-description");
Form.Separator = plain("form-separator");
Form.LinkAccessory = plain("form-link");

const ActionPanel = plain("action-panel");
ActionPanel.Section = plain("action-panel-section");
// A submenu stays a level of its own in Droppy's ⌘K menu.
ActionPanel.Submenu = plain("action-panel-submenu");

function actionElement(kind, props, extra, handler) {
  const base = { kind, title: props.title, icon: props.icon, shortcut: props.shortcut, style: props.style };
  return h("action", Object.assign(base, extra, handler ? { handler } : {}));
}
function Action(props) { return actionElement("custom", props, {}, props.onAction); }
Action.Style = { Regular: "regular", Destructive: "destructive" };
Action.CopyToClipboard = (props) => actionElement("copy", Object.assign({ title: "Copy to Clipboard" }, props), { content: contentText(props.content), concealed: !!props.concealed }, props.onCopy);
Action.Paste = (props) => actionElement("paste", Object.assign({ title: "Paste" }, props), { content: contentText(props.content) }, props.onPaste);
Action.OpenInBrowser = (props) => actionElement("open", Object.assign({ title: "Open in Browser" }, props), { target: String(props.url) }, props.onOpen);
Action.Open = (props) => actionElement("open", props, { target: String(props.target), application: appName(props.application) }, props.onOpen);
Action.OpenWith = (props) => actionElement("open", Object.assign({ title: "Open With" }, props), { target: String(props.path) }, props.onOpen);
Action.ShowInFinder = (props) => actionElement("show-in-finder", Object.assign({ title: "Show in Finder" }, props), { target: String(props.path) }, props.onShow);
Action.Trash = (props) => actionElement("trash", Object.assign({ title: "Move to Trash", style: "destructive" }, props), { paths: [].concat(props.paths || []) }, props.onTrash);
Action.SubmitForm = (props) => actionElement("submit", Object.assign({ title: "Submit" }, props), {}, props.onSubmit);
Action.ToggleQuickLook = (props) => actionElement("quicklook", Object.assign({ title: "Quick Look", shortcut: Keyboard.Shortcut.Common.ToggleQuickLook }, props), {}, null);
Action.CreateQuicklink = (props) => actionElement("create-quicklink", Object.assign({ title: "Create Quicklink" }, props), { quicklink: props.quicklink }, null);
Action.CreateSnippet = (props) => actionElement("create-snippet", Object.assign({ title: "Create Snippet" }, props), { snippet: props.snippet }, null);
Action.PickDate = (props) => actionElement("pick-date", Object.assign({ title: "Pick Date" }, props), { dateType: props.type || "dateTime", min: props.min, max: props.max }, props.onChange);
Action.PickDate.Type = { Date: "date", DateTime: "dateTime" };
Action.PickDate.isFullDay = () => false;
Action.Push = function PushAction(props) {
  const nav = useNavigation();
  const onAction = () => { nav.push(props.target); if (props.onPush) props.onPush(); };
  return actionElement("custom", props, {}, onAction);
};
function contentText(content) {
  if (content === undefined || content === null) return "";
  if (typeof content === "object") return content.text || content.html || content.file || "";
  return String(content);
}
function appName(application) {
  if (!application) return null;
  if (typeof application === "string") return application;
  return application.path || application.bundleId || application.name || null;
}

// A menu bar command's tree: its icon, title and tooltip, and the items
// Droppy builds a native menu from when it is clicked.
function MenuBarExtra(props) {
  const rest = {};
  for (const key of Object.keys(props)) if (key !== "children") rest[key] = props[key];
  return h("menubar", rest, props.children);
}
MenuBarExtra.Item = withSlots("menubar-item", ["alternate"]);
MenuBarExtra.Section = plain("menubar-section");
MenuBarExtra.Submenu = plain("menubar-submenu");
MenuBarExtra.Separator = plain("menubar-separator");

// ---------------------------------------------------------------- values

const Icon = new Proxy({}, { get: (target, name) => (typeof name === "string" ? "droppy-icon:" + name : undefined) });
const Color = {
  Blue: "raycast-blue", Green: "raycast-green", Magenta: "raycast-magenta", Orange: "raycast-orange",
  Purple: "raycast-purple", Red: "raycast-red", Yellow: "raycast-yellow",
  PrimaryText: "raycast-primary-text", SecondaryText: "raycast-secondary-text",
};
const Image = { Mask: { Circle: "circle", RoundedRectangle: "roundedRectangle" } };
const Keyboard = {
  Shortcut: {
    Common: {
      Copy: { modifiers: ["cmd", "shift"], key: "c" }, CopyDeeplink: { modifiers: ["cmd", "shift"], key: "c" },
      CopyName: { modifiers: ["cmd", "shift"], key: "." }, CopyPath: { modifiers: ["cmd", "shift"], key: "," },
      Duplicate: { modifiers: ["cmd"], key: "d" }, Edit: { modifiers: ["cmd"], key: "e" },
      MoveDown: { modifiers: ["cmd", "shift"], key: "arrowDown" }, MoveUp: { modifiers: ["cmd", "shift"], key: "arrowUp" },
      New: { modifiers: ["cmd"], key: "n" }, Open: { modifiers: ["cmd"], key: "o" },
      OpenWith: { modifiers: ["cmd", "shift"], key: "o" }, Pin: { modifiers: ["cmd", "shift"], key: "p" },
      Refresh: { modifiers: ["cmd"], key: "r" }, Remove: { modifiers: ["ctrl"], key: "x" },
      RemoveAll: { modifiers: ["ctrl", "shift"], key: "x" }, ToggleQuickLook: { modifiers: ["cmd"], key: "y" },
    },
  },
};
const persistentHandlers = new Map();
function handlerIDPersistent(fn) { const id = "p" + nextFunctionID++; persistentHandlers.set(id, fn); return id; }

const Toast = class Toast {
  constructor(options) {
    this.id = "toast-" + nextRequestID++;
    this._style = options.style || "SUCCESS";
    this._title = options.title || "";
    this._message = options.message;
    this._primaryAction = options.primaryAction;
    this._secondaryAction = options.secondaryAction;
  }
  get style() { return this._style; } set style(value) { this._style = value; this._publish(); }
  get title() { return this._title; } set title(value) { this._title = value; this._publish(); }
  get message() { return this._message; } set message(value) { this._message = value; this._publish(); }
  get primaryAction() { return this._primaryAction; } set primaryAction(value) { this._primaryAction = value; this._primaryID = null; this._publish(); }
  get secondaryAction() { return this._secondaryAction; } set secondaryAction(value) { this._secondaryAction = value; this._secondaryID = null; this._publish(); }
  _action(action, key) {
    if (!action) return null;
    if (!this[key] && action.onAction) {
      const toast = this;
      this[key] = handlerIDPersistent(() => action.onAction(toast));
    }
    return { title: String(action.title || ""), shortcut: action.shortcut || null, handler: this[key] ? { $fn: this[key] } : null };
  }
  _publish() {
    send({ t: "toast", id: this.id, style: this._style, title: String(this._title || ""), message: this._message ? String(this._message) : null,
      primaryAction: this._action(this._primaryAction, "_primaryID"), secondaryAction: this._action(this._secondaryAction, "_secondaryID") });
  }
  async show() { this._publish(); }
  async hide() { send({ t: "toast-hide", id: this.id }); }
};
Toast.Style = { Success: "SUCCESS", Failure: "FAILURE", Animated: "ANIMATED" };

async function showToast(optionsOrStyle, title, message) {
  const options = typeof optionsOrStyle === "object" && optionsOrStyle !== null ? optionsOrStyle : { style: optionsOrStyle, title, message };
  const toast = new Toast(options);
  toast._publish();
  return toast;
}
async function showHUD(title) { send({ t: "hud", title: String(title || "") }); }

// ---------------------------------------------------------------- storage

function ensureDirectory(directory) { try { fs.mkdirSync(directory, { recursive: true }); } catch (e) {} }
ensureDirectory(SUPPORT_DIR);
const LocalStorage = {
  async getItem(key) {
    const item = await request("localStorage.getItem", { key: String(key) });
    return item.exists ? item.value : undefined;
  },
  async setItem(key, value) { await request("localStorage.setItem", { key: String(key), value }); },
  async removeItem(key) { await request("localStorage.removeItem", { key: String(key) }); },
  async allItems() { return request("localStorage.allItems"); },
  async clear() { await request("localStorage.clear"); },
};

class Cache {
  constructor(options) {
    const namespace = options && options.namespace ? String(options.namespace).replace(/[^A-Za-z0-9_.-]/g, "_") : "default";
    this.directory = path.join(SUPPORT_DIR, "cache");
    ensureDirectory(this.directory);
    this.file = path.join(this.directory, namespace + ".json");
    this.subscribers = new Set();
    try { this.items = JSON.parse(fs.readFileSync(this.file, "utf8")); } catch (e) { this.items = {}; }
    // Bound, as extensions pass them on unbound (useSyncExternalStore(cache.subscribe, ...)).
    for (const name of ["get", "has", "set", "remove", "clear", "subscribe"]) this[name] = this[name].bind(this);
  }
  get storageDirectory() { return this.directory; }
  get isEmpty() { return Object.keys(this.items).length === 0; }
  get(key) { return this.items[key]; }
  has(key) { return Object.prototype.hasOwnProperty.call(this.items, key); }
  set(key, value) { this.items[key] = value; this._save(); this.subscribers.forEach((fn) => fn(key, value)); }
  remove(key) { const had = this.has(key); delete this.items[key]; this._save(); this.subscribers.forEach((fn) => fn(key, undefined)); return had; }
  clear(options) { this.items = {}; this._save(); if (!options || options.notifySubscribers !== false) this.subscribers.forEach((fn) => fn(undefined, undefined)); }
  subscribe(fn) { this.subscribers.add(fn); return () => this.subscribers.delete(fn); }
  _save() { try { fs.writeFileSync(this.file, JSON.stringify(this.items)); } catch (e) {} }
}

// ---------------------------------------------------------------- sign-in (OAuth with PKCE)

function base64url(buffer) { return buffer.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, ""); }
const RedirectMethod = { Web: "web", App: "app", AppURI: "appURI" };
// The redirect addresses the public API documents for each method. Droppy
// catches the app ones inside its sign-in window; the web one needs a page
// it cannot use, and the sign-in says so.
function redirectURIFor(method) {
  const name = encodeURIComponent(EXT_NAME);
  if (method === "app") return "raycast://oauth?package_name=" + name;
  if (method === "appURI") return "com.raycast:/oauth?package_name=" + name;
  return "https://raycast.com/redirect?packageName=" + name;
}
function normalizeTokens(options) {
  if (!options) return null;
  if (options.access_token !== undefined) {
    return { accessToken: options.access_token, refreshToken: options.refresh_token || null, idToken: options.id_token || null,
      expiresIn: options.expires_in || null, scope: options.scope || null, updatedAt: Date.now() };
  }
  return { accessToken: options.accessToken, refreshToken: options.refreshToken || null, idToken: options.idToken || null,
    expiresIn: options.expiresIn || null, scope: options.scope || null, updatedAt: Date.now() };
}
function tokenSet(stored) {
  if (!stored || !stored.accessToken) return undefined;
  const updatedAt = new Date(stored.updatedAt || Date.now());
  return {
    accessToken: stored.accessToken,
    refreshToken: stored.refreshToken || undefined,
    idToken: stored.idToken || undefined,
    expiresIn: stored.expiresIn || undefined,
    scope: stored.scope || undefined,
    updatedAt,
    isExpired() { return !!this.expiresIn && Date.now() > updatedAt.getTime() + (this.expiresIn - 10) * 1000; },
  };
}
class PKCEClient {
  constructor(options) {
    options = options || {};
    this.redirectMethod = options.redirectMethod || RedirectMethod.Web;
    this.providerName = options.providerName || "";
    this.providerIcon = options.providerIcon;
    this.providerId = options.providerId || options.providerName || "default";
    this.description = options.description;
  }
  async authorizationRequest(options) {
    const codeVerifier = base64url(crypto.randomBytes(32));
    const codeChallenge = base64url(crypto.createHash("sha256").update(codeVerifier).digest());
    const state = base64url(crypto.randomBytes(16));
    const redirectURI = redirectURIFor(this.redirectMethod);
    return {
      codeChallenge, codeVerifier, state, redirectURI,
      toURL() {
        const url = new URL(options.endpoint);
        const params = Object.assign({
          response_type: "code", client_id: options.clientId, redirect_uri: redirectURI, scope: options.scope,
          state, code_challenge: codeChallenge, code_challenge_method: "S256",
        }, options.extraParameters || {});
        for (const key of Object.keys(params)) if (params[key] !== undefined && params[key] !== null) url.searchParams.set(key, String(params[key]));
        return url.toString();
      },
    };
  }
  async authorize(requestOrOptions) {
    const isRequest = requestOrOptions && typeof requestOrOptions.toURL === "function";
    const url = isRequest ? requestOrOptions.toURL() : String(requestOrOptions && requestOrOptions.url);
    const result = await request("oauth.authorize", {
      url,
      redirectURI: isRequest ? requestOrOptions.redirectURI : null,
      fallbackRedirectURI: redirectURIFor(this.redirectMethod),
      state: isRequest ? requestOrOptions.state : null,
      providerName: this.providerName, providerId: this.providerId, description: this.description || null,
    });
    return { authorizationCode: result.authorizationCode };
  }
  async setTokens(options) { await request("oauth.setTokens", { providerId: this.providerId, providerName: this.providerName, tokens: normalizeTokens(options) }); }
  async getTokens() { return tokenSet(await request("oauth.getTokens", { providerId: this.providerId })); }
  async removeTokens() { await request("oauth.removeTokens", { providerId: this.providerId }); }
}

// ---------------------------------------------------------------- api

function unsupported(name) {
  return async () => { throw new Error(name + " is not available in Allie."); };
}

// ---------------------------------------------------------------- AI

// Thunderstorm AI answers, with the models the user set up there, once the
// user allowed this extension to ask (a glass dialog the first time). The
// launch and every answer say whether AI is on and what the user decided:
// true, false, or null before the first question.
let aiAccess = { enabled: false, decision: null };
function aiAvailable() {
  if (!aiAccess || !aiAccess.enabled || aiAccess.decision === false) return false;
  // Nothing in the background may ask, so there only an extension allowed
  // before can use it.
  return aiAccess.decision === true || environment.launchType !== "background";
}
function abortError() {
  const error = new Error("This operation was aborted");
  error.name = "AbortError";
  error.code = "ABORT_ERR";
  return error;
}
// `AI.Model`: the documented names, plus any other name a bundle built
// against an older or newer API reads, as the value the API gives it
// ("OpenAI_GPT-4o" is "openai-gpt-4o"). Droppy maps that value to the
// nearest model the user enabled, or the default model.
function modelValue(name) { return String(name).toLowerCase().replace(/_/g, "-"); }
const AI_MODEL_NAMES = [
  "OpenAI_GPT-4", "OpenAI_GPT-4o", "OpenAI_GPT-4o_mini", "OpenAI_GPT-4.1", "OpenAI_GPT-4.1_mini", "OpenAI_GPT-4.1_nano",
  "OpenAI_GPT-5_mini", "OpenAI_GPT-5_nano", "OpenAI_GPT-5.1", "OpenAI_GPT-5.2", "OpenAI_GPT-5.3_Instant", "OpenAI_GPT-5.3_Codex",
  "OpenAI_GPT-5.4", "OpenAI_GPT-5.4_mini", "OpenAI_GPT-5.4_nano", "OpenAI_GPT-5.5", "OpenAI_GPT-5.5_Instant",
  "OpenAI_GPT-5.6_Sol", "OpenAI_GPT-5.6_Terra", "OpenAI_GPT-5.6_Luna", "OpenAI_GPT-6_Astra", "OpenAI_GPT-6_Sol", "OpenAI_GPT-6_Luna",
  "OpenAI_o3-mini", "OpenAI_o4-mini", "Groq_GPT-OSS_20b", "Groq_GPT-OSS_120b",
  "Anthropic_Claude_Haiku_4.5", "Anthropic_Claude_Sonnet_4.6", "Anthropic_Claude_Sonnet_5", "Anthropic_Claude_Opus_4.7",
  "Anthropic_Claude_Opus_4.8", "Anthropic_Claude_Opus_5", "Anthropic_Claude_Opus_5.5", "Anthropic_Claude_Fable_5.1",
  "Perplexity_Sonar", "Perplexity_Sonar_Pro",
  "Mistral_Nemo", "Mistral_Large", "Mistral_Medium", "Mistral_Small", "Mistral_Codestral",
  "Google_Gemini_2.5_Pro", "Google_Gemini_2.5_Flash", "Google_Gemini_2.5_Flash_Lite", "Google_Gemini_3_Flash",
  "Google_Gemini_3.1_Pro", "Google_Gemini_3.1_Flash_Lite", "Google_Gemini_3.5_Flash", "Google_Gemini_3.5_Flash_Lite",
  "Google_Gemini_3.6_Flash", "Google_Gemini_3.7_Flash", "Google_Gemini_3.8_Flash",
  "xAI_Grok-4.3", "xAI_Grok-4.5", "xAI_Grok-4.6", "xAI_Grok-4.7",
  "Vercel_GLM-5.2", "Vercel_GLM-5.3", "Vercel_GLM-5.3_Flash", "Vercel_Kimi_K2.7_Code", "Vercel_Kimi_K3", "Vercel_Gemma_4_31B",
  "Vercel_Inkling", "Vercel_Inkling_Small", "Vercel_DeepSeek_V4_Flash", "Vercel_DeepSeek_V4.1_Flash", "Vercel_DeepSeek_V4_Pro",
  "Vercel_Qwen3.8_Max",
];
const AIModel = new Proxy(
  Object.fromEntries(AI_MODEL_NAMES.map((name) => [name, modelValue(name)])),
  { get: (target, name) => (typeof name !== "string" || name in target ? target[name] : modelValue(name)) },
);
// What `AI.ask` returns is the answer's promise and an event emitter at
// once: "data" brings each new piece of the answer as it arrives.
const EMITTER_METHODS = [
  "on", "once", "off", "addListener", "prependListener", "prependOnceListener", "removeListener",
  "removeAllListeners", "emit", "listeners", "rawListeners", "listenerCount", "eventNames", "setMaxListeners", "getMaxListeners",
];
function ask(prompt, options) {
  options = options || {};
  const emitter = new EventEmitter();
  const signal = options.signal;
  const promise = new Promise((resolve, reject) => {
    if (signal && signal.aborted) { reject(abortError()); return; }
    // `{ id }` names a model the extension itself provides, which Droppy
    // does not run; its id is matched like any other name.
    const model = options.model && typeof options.model === "object" ? options.model.id : options.model;
    const creativity = options.creativity;
    const started = streamingRequest("ai.ask", {
      prompt: prompt === undefined || prompt === null ? "" : String(prompt),
      model: model === undefined || model === null ? null : String(model),
      creativity: creativity === undefined || creativity === null ? null : String(creativity),
    }, (chunk) => emitter.emit("data", chunk));
    const watchesSignal = !!signal && typeof signal.addEventListener === "function";
    const onAbort = () => { cancelRequest(started.id); reject(abortError()); };
    if (watchesSignal) signal.addEventListener("abort", onAbort, { once: true });
    started.promise.then(
      (answer) => { if (watchesSignal) signal.removeEventListener("abort", onAbort); resolve(answer === undefined ? "" : answer); },
      (error) => { if (watchesSignal) signal.removeEventListener("abort", onAbort); reject(error); });
  });
  for (const name of EMITTER_METHODS) {
    promise[name] = function (...args) {
      const result = emitter[name](...args);
      return result === emitter ? promise : result;
    };
  }
  return promise;
}
const AI = { ask, Model: AIModel, Creativity: { None: "none", Low: "low", Medium: "medium", High: "high", Maximum: "maximum" } };

const BrowserExtension = { getContent: unsupported("The browser extension"), getTabs: unsupported("The browser extension") };
const WindowManagement = { getActiveWindow: unsupported("Window management"), getWindowsOnActiveDesktop: unsupported("Window management"), getDesktops: unsupported("Window management"), setWindowBounds: unsupported("Window management") };

const environment = {
  appearance: "dark",
  textSize: "medium",
  raycastVersion: "1.100.0",
  ownerOrAuthorName: "",
  extensionName: EXT_NAME,
  commandName: COMMAND,
  commandMode: "view",
  assetsPath: path.join(EXT_DIR, "assets"),
  supportPath: SUPPORT_DIR,
  isDevelopment: false,
  launchType: "userInitiated",
  theme: "dark",
  // AI only while Thunderstorm AI is on and the user has not refused this
  // extension. What Droppy cannot give an extension yet: the browser
  // extension and window management. Everything else is there.
  canAccess: (feature) => (feature === AI ? aiAvailable() : !(feature === BrowserExtension || feature === WindowManagement)),
};

api = {
  // Components
  List, Grid, Detail, Form, ActionPanel, Action, MenuBarExtra,
  // Values
  Icon, Color, Image, Keyboard, Toast,
  Alert: { ActionStyle: { Default: "default", Cancel: "cancel", Destructive: "destructive" } },
  LaunchType: { UserInitiated: "userInitiated", Background: "background" },
  PopToRootType: { Default: "default", Immediate: "immediate", Suspended: "suspended" },
  environment,
  // Hooks
  useNavigation,
  // Preferences
  getPreferenceValues: () => launch.preferences || {},
  openExtensionPreferences: () => request("openPreferences", { scope: "extension" }),
  openCommandPreferences: () => request("openPreferences", { scope: "command" }),
  // Feedback
  showToast, showHUD,
  confirmAlert: async (options) => {
    const accepted = await request("confirmAlert", {
      title: options.title, message: options.message || null,
      primaryTitle: options.primaryAction && options.primaryAction.title ? options.primaryAction.title : null,
      destructive: !!(options.primaryAction && options.primaryAction.style === "destructive"),
      dismissTitle: options.dismissAction && options.dismissAction.title ? options.dismissAction.title : null,
    });
    if (accepted && options.primaryAction && options.primaryAction.onAction) options.primaryAction.onAction();
    if (!accepted && options.dismissAction && options.dismissAction.onAction) options.dismissAction.onAction();
    return !!accepted;
  },
  // Storage
  LocalStorage, Cache,
  // Clipboard
  Clipboard: {
    copy: (content, options) => request("clipboard.copy", clipboardContent(content, options)),
    paste: (content) => request("clipboard.paste", clipboardContent(content)),
    readText: (options) => request("clipboard.readText", options || null),
    read: async (options) => {
      const content = await request("clipboard.read", options || null);
      return content || { text: undefined };
    },
    clear: () => request("clipboard.clear"),
  },
  // Window and system
  open: (target, application) => request("open", { target: String(target), application: appName(application) }),
  closeMainWindow: (options) => request("closeMainWindow", options || null),
  popToRoot: (options) => request("popToRoot", options || null),
  clearSearchBar: () => request("clearSearchBar"),
  showInFinder: (target) => request("showInFinder", { target: String(target) }),
  trash: (paths) => request("trash", { paths: [].concat(paths) }),
  getSelectedText: () => request("getSelectedText"),
  getSelectedFinderItems: () => request("getSelectedFinderItems"),
  getFrontmostApplication: () => request("getFrontmostApplication"),
  getApplications: (target) => request("getApplications", { target: target ? String(target) : null }),
  getDefaultApplication: (target) => request("getDefaultApplication", { target: String(target) }),
  launchCommand: (options) => request("launchCommand", serializeValue(options || {})),
  updateCommandMetadata: (metadata) => request("metadata", serializeValue(metadata || {})),
  captureException: (error) => logLine(error),
  // AI through Thunderstorm AI; the other two are not available in Droppy
  AI, BrowserExtension, WindowManagement,
  OAuth: { RedirectMethod, PKCEClient, TokenSet: class TokenSet {} },
};
function clipboardContent(content, options) {
  const concealed = !!(options && options.concealed);
  if (content && typeof content === "object") return { text: content.text || null, html: content.html || null, file: content.file || null, concealed };
  return { text: content === undefined || content === null ? "" : String(content), concealed };
}

// ---------------------------------------------------------------- input from Droppy

function callHandler(id, args) {
  const fn = findHandler(id) || persistentHandlers.get(id);
  if (!fn) return;
  try {
    const result = fn.apply(null, (args || []).map(reviveValue));
    if (result && typeof result.then === "function") result.catch((error) => reportError(error, false));
  } catch (error) {
    reportError(error, false);
  }
}
function reviveValue(value) {
  if (value && typeof value === "object" && typeof value.$date === "string") return new Date(value.$date);
  if (Array.isArray(value)) return value.map(reviveValue);
  if (value && typeof value === "object") { const out = {}; for (const key of Object.keys(value)) out[key] = reviveValue(value[key]); return out; }
  return value;
}

const input = readline.createInterface({ input: process.stdin });
input.on("line", (line) => {
  let message;
  try { message = JSON.parse(line); } catch (e) { return; }
  switch (message.t) {
    case "launch": start(message); break;
    case "call": callHandler(message.handler, message.args); break;
    case "chunk": {
      const listener = streamListeners.get(message.id);
      if (!listener) break;
      try { listener(message.text === undefined || message.text === null ? "" : String(message.text)); } catch (error) { reportError(error, false); }
      break;
    }
    case "res": {
      if (message.ai) aiAccess = message.ai;
      streamListeners.delete(message.id);
      const pending = pendingRequests.get(message.id);
      if (!pending) break;
      pendingRequests.delete(message.id);
      if (message.error) pending.reject(new Error(message.error)); else pending.resolve(message.result === null ? undefined : message.result);
      break;
    }
    case "pop": if (navigation) navigation.pop(); break;
    default: break;
  }
});
input.on("close", () => process.exit(0));

// ---------------------------------------------------------------- start

function start(message) {
  if (rendererStarted) return;
  rendererStarted = true;
  launch = Object.assign(launch, message);
  environment.appearance = launch.appearance || "dark";
  environment.theme = environment.appearance;
  environment.launchType = launch.launchType || "userInitiated";
  environment.commandMode = launch.mode || "view";
  environment.ownerOrAuthorName = launch.owner || "";
  environment.isDevelopment = !!launch.isDevelopment;
  if (launch.extensionName) environment.extensionName = launch.extensionName;
  if (launch.ai) aiAccess = launch.ai;

  let exported;
  try {
    const loaded = require(path.join(EXT_DIR, COMMAND + ".js"));
    exported = loaded && loaded.default !== undefined ? loaded.default : loaded;
  } catch (error) {
    reportError(error, true);
    return;
  }
  const props = { arguments: launch.arguments || {}, launchType: environment.launchType, launchContext: launch.launchContext || undefined, fallbackText: launch.fallbackText || undefined };

  if (launch.mode === "no-view") {
    Promise.resolve()
      .then(() => exported(props))
      .then(() => send({ t: "done" }), (error) => { reportError(error, true); send({ t: "done" }); });
    return;
  }

  const root = reconciler.createContainer(container, 0, null, false, null, "", (error) => reportError(error, false), null);
  if (launch.mode === "menu-bar") {
    // No navigation in the menu bar: the command's tree is its menu.
    reconciler.updateContainer(
      h(ErrorBoundary, { menuBar: true }, h(React.Suspense, { fallback: h("menubar", { isLoading: true }) }, h(exported, props))),
      root, null, null);
  } else {
    reconciler.updateContainer(h(NavigationRoot, { root: h(exported, props) }), root, null, null);
  }
  send({ t: "ready" });
}
"""#
}
