import DroppyKit
//
//  ThunderstormExtensionUtilsScript.swift
//  Droppy
//
//  Droppy's own implementation of the common utilities package extensions
//  use beside the API (`@raycast/utils`), written from its public
//  documentation: data hooks (fetch, promise, cached promise and state,
//  local storage, exec, SQL, streamed JSON), forms with validation, frecency
//  sorting, icons (favicon, avatar, progress), AppleScript, failure toasts,
//  deeplinks, an AI answer (`useAI`, over the API's `AI.ask`), and sign-in
//  helpers (`OAuthService`, `withAccessToken`).
//
//  Store bundles carry their own copy, compiled in; this one is what a
//  bundle that left the package out gets instead (the host script resolves
//  `@raycast/utils` here only when the bundle cannot). Written next to the
//  host script by `ThunderstormExtensionRuntime`.
//
//  Favicons come from the site itself (`/favicon.ico`), never from a
//  third-party favicon service.
//

enum ThunderstormExtensionUtilsScript {
    static let source = #"""
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const React = require("react");
const api = require("@raycast/api");
const fs = require("fs");
const os = require("os");
const path = require("path");
const crypto = require("crypto");
const childProcess = require("child_process");
const h = React.createElement;

// ---------------------------------------------------------------- helpers

function stableKey(value) {
  try {
    return JSON.stringify(value, (key, inner) => (typeof inner === "function" ? String(inner) : inner));
  } catch (error) {
    return String(Math.random());
  }
}
function hash(value) { return crypto.createHash("sha256").update(String(value)).digest("hex").slice(0, 24); }
function useLatest(value) { const ref = React.useRef(value); ref.current = value; return ref; }

async function showFailureToast(error, options) {
  options = options || {};
  const message = error instanceof Error ? error.message : String(error);
  return api.showToast({
    style: api.Toast.Style.Failure,
    title: options.title || "Something went wrong",
    message: options.message || message,
    primaryAction: options.primaryAction || {
      title: "Copy Logs",
      onAction: (toast) => { api.Clipboard.copy(error instanceof Error ? String(error.stack || error.message) : String(error)); toast.hide(); },
    },
  });
}

// ---------------------------------------------------------------- promises

function usePromiseCore(fn, args, options, cache) {
  args = args || [];
  options = options || {};
  const execute = options.execute !== false;
  const argsKey = stableKey(args);
  const cacheKey = cache ? cache.key : null;
  const [state, setState] = React.useState(() => {
    let cached;
    if (cache && cache.store.has(cacheKey)) {
      try { cached = JSON.parse(cache.store.get(cacheKey)); } catch (e) { cached = undefined; }
    }
    return { isLoading: execute, data: cached !== undefined ? cached : options.initialData, error: undefined };
  });
  const latest = useLatest({ fn, args, options, cache, argsKey, cacheKey });
  const callID = React.useRef(0);
  const lifecycle = React.useRef(0);
  const active = React.useRef(true);
  const loading = React.useRef(false);
  const activeAbort = React.useRef(null);
  const pagination = React.useRef({ page: 0, cursor: undefined, hasMore: false, paged: null, data: [] });
  const [hasMore, setHasMore] = React.useState(false);

  const run = React.useCallback(async (append) => {
    if (!active.current) return undefined;
    const { fn, args, options, cache, argsKey, cacheKey } = latest.current;
    const previous = pagination.current;
    if (append && (loading.current || !previous.paged || !previous.hasMore
        || previous.argsKey !== argsKey || previous.cacheKey !== cacheKey)) return undefined;
    const id = ++callID.current;
    const isCurrent = () => active.current && id === callID.current
      && latest.current.argsKey === argsKey && latest.current.cacheKey === cacheKey
      && (latest.current.options.execute !== false) === (options.execute !== false);
    loading.current = true;
    if (activeAbort.current) {
      activeAbort.current.controller.abort();
      if (activeAbort.current.ref.current === activeAbort.current.controller) activeAbort.current.ref.current = null;
      activeAbort.current = null;
    }
    if (options.abortable) {
      if (options.abortable.current) options.abortable.current.abort();
      const controller = new AbortController();
      options.abortable.current = controller;
      activeAbort.current = { controller, ref: options.abortable };
    }
    if (!append) {
      pagination.current = { page: 0, cursor: undefined, hasMore: false, paged: null, data: [], argsKey, cacheKey };
      setHasMore(false);
    }
    setState((current) => ({
      isLoading: true,
      data: options.keepPreviousData === false && !append ? options.initialData : current.data,
      error: undefined,
    }));
    try {
      if (options.onWillExecute) options.onWillExecute(args);
      let result;
      if (append) {
        const page = previous.page + 1;
        const lastItem = previous.data[previous.data.length - 1];
        const next = await previous.paged({ page, cursor: previous.cursor, lastItem });
        if (!isCurrent()) return undefined;
        result = previous.data.concat(next.data || []);
        pagination.current = { ...previous, page, cursor: next.cursor, hasMore: !!next.hasMore, data: result };
      } else {
        result = fn(...args);
        if (typeof result === "function") {
          // A paginated source: each page from where the last ended.
          const paged = result;
          const first = await paged({ page: 0, cursor: undefined, lastItem: undefined });
          if (!isCurrent()) return undefined;
          result = first.data || [];
          pagination.current = { page: 0, cursor: first.cursor, hasMore: !!first.hasMore, paged, data: result, argsKey, cacheKey };
        } else {
          result = await result;
        }
      }
      if (!isCurrent()) return result;
      if (cache && !pagination.current.paged) {
        try { cache.store.set(cacheKey, JSON.stringify(result)); } catch (e) {}
      }
      setHasMore(pagination.current.hasMore);
      setState({ isLoading: false, data: result, error: undefined });
      if (options.onData) options.onData(result);
      return result;
    } catch (error) {
      if (!isCurrent()) return undefined;
      if (error && error.name === "AbortError") {
        setState((current) => ({ ...current, isLoading: false }));
        return undefined;
      }
      setState((current) => ({ isLoading: false, data: current.data, error }));
      if (options.onError) options.onError(error);
      else if (options.failureToastOptions !== false) showFailureToast(error, options.failureToastOptions || {});
      return undefined;
    } finally {
      if (id === callID.current) loading.current = false;
    }
  }, []);

  React.useEffect(() => {
    active.current = true;
    if (execute) run(false);
    else setState((current) => (current.isLoading ? { ...current, isLoading: false } : current));
    return () => {
      active.current = false;
      lifecycle.current += 1;
      callID.current += 1;
      loading.current = false;
      pagination.current = { page: 0, cursor: undefined, hasMore: false, paged: null, data: [] };
      if (activeAbort.current) {
        activeAbort.current.controller.abort();
        if (activeAbort.current.ref.current === activeAbort.current.controller) activeAbort.current.ref.current = null;
        activeAbort.current = null;
      }
    };
  }, [argsKey, cacheKey, execute]);

  const revalidate = React.useCallback(() => run(false), [run]);
  const mutate = React.useCallback(async (asyncUpdate, mutateOptions) => {
    const generation = lifecycle.current;
    const { argsKey, cacheKey } = latest.current;
    const isCurrent = () => active.current && generation === lifecycle.current
      && latest.current.argsKey === argsKey && latest.current.cacheKey === cacheKey;
    mutateOptions = mutateOptions || {};
    let previous;
    if (isCurrent() && mutateOptions.optimisticUpdate) {
      setState((current) => { previous = current.data; return { ...current, data: mutateOptions.optimisticUpdate(current.data) }; });
    }
    try {
      const result = asyncUpdate ? await asyncUpdate : undefined;
      if (isCurrent() && mutateOptions.shouldRevalidateAfter !== false) await run(false);
      return result;
    } catch (error) {
      if (isCurrent() && mutateOptions.optimisticUpdate) {
        setState((current) => ({ ...current, data: mutateOptions.rollbackOnError
          ? (typeof mutateOptions.rollbackOnError === "function" ? mutateOptions.rollbackOnError(current.data) : previous)
          : previous }));
      }
      throw error;
    }
  }, [run]);

  const paginationValue = pagination.current.paged
    ? { pageSize: options.pageSize || 50, hasMore, onLoadMore: () => { if (pagination.current.hasMore) run(true); } }
    : undefined;
  return { ...state, revalidate, mutate, pagination: paginationValue };
}

function usePromise(fn, args, options) {
  return usePromiseCore(fn, args, options, null);
}

function useCachedPromise(fn, args, options) {
  const store = React.useMemo(() => new api.Cache({ namespace: "droppy-utils-promises" }), []);
  const key = hash(String(fn) + stableKey(args || []));
  return usePromiseCore(fn, args, options, { store, key });
}

// ---------------------------------------------------------------- state

function useCachedState(key, initialState, config) {
  const store = React.useMemo(() => new api.Cache({ namespace: (config && config.cacheNamespace) || "droppy-utils-state" }), [config && config.cacheNamespace]);
  const read = () => {
    if (!store.has(key)) return initialState;
    try { return JSON.parse(store.get(key)); } catch (e) { return initialState; }
  };
  const [value, setValue] = React.useState(read);
  React.useEffect(() => store.subscribe((changedKey) => { if (changedKey === key || changedKey === undefined) setValue(read()); }), [store, key]);
  const latest = useLatest(value);
  const set = React.useCallback((next) => {
    const resolved = typeof next === "function" ? next(latest.current) : next;
    store.set(key, JSON.stringify(resolved === undefined ? null : resolved));
    setValue(resolved);
  }, [store, key]);
  return [value, set];
}

function useLocalStorage(key, initialValue) {
  const [state, setState] = React.useState({ value: initialValue, isLoading: true });
  React.useEffect(() => {
    let alive = true;
    api.LocalStorage.getItem(key).then((stored) => {
      if (!alive) return;
      let value = initialValue;
      if (stored !== undefined) { try { value = JSON.parse(stored); } catch (e) { value = stored; } }
      setState({ value, isLoading: false });
    });
    return () => { alive = false; };
  }, [key]);
  const setValue = React.useCallback(async (value) => {
    setState({ value, isLoading: false });
    await api.LocalStorage.setItem(key, JSON.stringify(value));
  }, [key]);
  const removeValue = React.useCallback(async () => {
    setState({ value: undefined, isLoading: false });
    await api.LocalStorage.removeItem(key);
  }, [key]);
  return { value: state.value, setValue, removeValue, isLoading: state.isLoading };
}

// ---------------------------------------------------------------- fetch

async function defaultParseResponse(response) {
  if (!response.ok) throw new Error(response.statusText || "Request failed with status " + response.status);
  const type = response.headers.get("content-type") || "";
  if (type.includes("json")) return response.json();
  return response.text();
}

function useFetch(url, options) {
  options = options || {};
  const { parseResponse, mapResult, initialData, keepPreviousData, execute, onError, onData, onWillExecute, failureToastOptions, ...fetchOptions } = options;
  const latest = useLatest({ parseResponse, mapResult });
  const isPaginated = typeof url === "function";
  const fn = React.useCallback((target, init) => {
    const parse = async (response) => (latest.current.parseResponse || defaultParseResponse)(response);
    if (isPaginated) {
      return async (page) => {
        const response = await fetch(target(page), init);
        const parsed = await parse(response);
        if (latest.current.mapResult) return latest.current.mapResult(parsed);
        return { data: parsed, hasMore: false };
      };
    }
    return (async () => {
      const response = await fetch(target, init);
      const parsed = await parse(response);
      return latest.current.mapResult ? latest.current.mapResult(parsed).data : parsed;
    })();
  }, [isPaginated]);
  return useCachedPromise(fn, [url, fetchOptions], { initialData, keepPreviousData, execute, onError, onData, onWillExecute, failureToastOptions });
}

function useStreamJSON(url, options) {
  options = options || {};
  const { filter, transform, dataPath, pageSize = 20, initialData, keepPreviousData, execute, onError, onData, onWillExecute, failureToastOptions, ...fetchOptions } = options;
  const latest = useLatest({ filter, transform, dataPath });
  const fn = React.useCallback((source, init) => async (page) => {
    let json;
    if (String(source).startsWith("file://") || String(source).startsWith("/")) {
      json = JSON.parse(fs.readFileSync(String(source).replace(/^file:\/\//, ""), "utf8"));
    } else {
      const response = await fetch(source, init);
      if (!response.ok) throw new Error(response.statusText);
      json = await response.json();
    }
    let items = json;
    const dataPathValue = latest.current.dataPath;
    if (typeof dataPathValue === "string" && dataPathValue) {
      for (const part of dataPathValue.split(".")) items = items ? items[part] : undefined;
    }
    items = Array.isArray(items) ? items : [];
    if (latest.current.filter) items = items.filter(latest.current.filter);
    if (latest.current.transform) items = items.map(latest.current.transform);
    const start = page.page * pageSize;
    return { data: items.slice(start, start + pageSize), hasMore: start + pageSize < items.length };
  }, [pageSize]);
  return usePromise(fn, [url, fetchOptions], { initialData, keepPreviousData, execute, onError, onData, onWillExecute, failureToastOptions, pageSize });
}

// ---------------------------------------------------------------- exec and SQL

function execFilePromise(file, args, options) {
  return new Promise((resolve, reject) => {
    const child = childProcess.execFile(file, args, options, (error, stdout, stderr) => {
      if (error) { error.stdout = stdout; error.stderr = stderr; reject(error); } else resolve({ stdout, stderr });
    });
    if (options && options.input !== undefined && child.stdin) { child.stdin.end(options.input); }
  });
}

function useExec(command, args, options) {
  if (!Array.isArray(args)) { options = args; args = []; }
  options = options || {};
  const { parseOutput, initialData, keepPreviousData, execute, onError, onData, onWillExecute, failureToastOptions, stripFinalNewline = true, shell, input, ...execOptions } = options;
  const latest = useLatest({ parseOutput });
  const fn = React.useCallback(async (cmd, cmdArgs) => {
    const runOptions = Object.assign({ maxBuffer: 64 * 1024 * 1024, input }, execOptions);
    const result = shell
      ? await execFilePromise(typeof shell === "string" ? shell : "/bin/zsh", ["-lc", [cmd].concat(cmdArgs).join(" ")], runOptions)
      : await execFilePromise(cmd, cmdArgs, runOptions);
    let stdout = String(result.stdout);
    if (stripFinalNewline) stdout = stdout.replace(/\r?\n$/, "");
    if (latest.current.parseOutput) return latest.current.parseOutput({ stdout, stderr: String(result.stderr), exitCode: 0 });
    return stdout;
  }, []);
  return useCachedPromise(fn, [command, args], { initialData, keepPreviousData, execute, onError, onData, onWillExecute, failureToastOptions });
}

async function executeSQL(databasePath, query) {
  const resolved = String(databasePath).replace(/^~(?=$|\/)/, os.homedir());
  // A copy, so the app that owns the database never sees it locked.
  const copy = path.join(os.tmpdir(), "droppy-sql-" + hash(resolved + Date.now() + Math.random()) + ".db");
  try {
    fs.copyFileSync(resolved, copy);
    for (const suffix of ["-wal", "-shm"]) { try { fs.copyFileSync(resolved + suffix, copy + suffix); } catch (e) {} }
  } catch (error) {
    if (error && (error.code === "EPERM" || error.code === "EACCES")) {
      throw new Error("Allie needs Full Disk Access to read " + path.basename(resolved) + ".");
    }
    throw error;
  }
  try {
    const { stdout } = await execFilePromise("/usr/bin/sqlite3", ["-json", "-readonly", copy, query], { maxBuffer: 256 * 1024 * 1024 });
    const text = String(stdout).trim();
    return text ? JSON.parse(text) : [];
  } finally {
    for (const suffix of ["", "-wal", "-shm"]) { try { fs.unlinkSync(copy + suffix); } catch (e) {} }
  }
}

function useSQL(databasePath, query, options) {
  options = options || {};
  const result = useCachedPromise(executeSQL, [databasePath, query], Object.assign({ failureToastOptions: false }, options));
  const needsPermission = !!(result.error && /Full Disk Access/.test(String(result.error.message)));
  const permissionView = needsPermission
    ? h(api.List, null, h(api.List.EmptyView, { icon: api.Icon.Lock, title: "Full Disk Access needed", description: String(result.error.message) }))
    : undefined;
  return Object.assign({}, result, { permissionView });
}

async function runAppleScript(script, args, options) {
  if (!Array.isArray(args)) { options = args; args = []; }
  options = options || {};
  const language = options.language === "JavaScript" ? "JavaScript" : "AppleScript";
  const flags = ["-l", language];
  if (options.humanReadableOutput === false) flags.push("-ss");
  const { stdout } = await execFilePromise("/usr/bin/osascript", flags.concat(["-e", script], args), { timeout: options.timeout || 0, signal: options.signal });
  const output = String(stdout).replace(/\n$/, "");
  return options.parseOutput ? options.parseOutput({ stdout: output, stderr: "", exitCode: 0 }) : output;
}

async function runPowerShellScript() { throw new Error("PowerShell scripts run on Windows only."); }

// ---------------------------------------------------------------- forms

const FormValidation = { Required: "required" };
function isEmptyValue(value) {
  if (value === undefined || value === null) return true;
  if (typeof value === "string") return value.trim() === "";
  if (Array.isArray(value)) return value.length === 0;
  return false;
}

function useForm(props) {
  props = props || {};
  const { onSubmit, validation, initialValues } = props;
  const [values, setValues] = React.useState(initialValues || {});
  const [errors, setErrors] = React.useState({});
  const refs = React.useRef({});
  const latest = useLatest({ values, onSubmit, validation });

  const validate = (id, value) => {
    const rules = latest.current.validation;
    const rule = rules ? rules[id] : undefined;
    if (!rule) return undefined;
    if (typeof rule === "function") return rule(value) || undefined;
    if (rule === FormValidation.Required && isEmptyValue(value)) return "The item is required";
    return undefined;
  };

  const handleSubmit = React.useCallback(async (submitted) => {
    const all = Object.assign({}, latest.current.values, submitted || {});
    const next = {};
    for (const id of Object.keys(latest.current.validation || {})) {
      const error = validate(id, all[id]);
      if (error) next[id] = error;
    }
    setErrors(next);
    const failed = Object.keys(next);
    if (failed.length > 0) {
      const ref = refs.current[failed[0]];
      if (ref && ref.focus) ref.focus();
      return false;
    }
    return latest.current.onSubmit ? latest.current.onSubmit(all) : undefined;
  }, []);

  const itemProps = new Proxy({}, {
    get(target, id) {
      if (typeof id !== "string") return undefined;
      return {
        id,
        value: values[id],
        error: errors[id],
        onChange: (value) => {
          setValues((current) => Object.assign({}, current, { [id]: value }));
          if (errors[id]) setErrors((current) => Object.assign({}, current, { [id]: undefined }));
        },
        onBlur: (event) => {
          const error = validate(id, event && event.target ? event.target.value : values[id]);
          if (error) setErrors((current) => Object.assign({}, current, { [id]: error }));
        },
        ref: (instance) => { refs.current[id] = instance; },
      };
    },
  });

  return {
    handleSubmit,
    itemProps,
    values,
    setValidationError: (id, error) => setErrors((current) => Object.assign({}, current, { [id]: error })),
    setValue: (id, value) => setValues((current) => Object.assign({}, current, { [id]: value })),
    reset: (next) => { setValues(next || initialValues || {}); setErrors({}); },
    focus: (id) => { const ref = refs.current[id]; if (ref && ref.focus) ref.focus(); },
  };
}

// ---------------------------------------------------------------- frecency

const HALF_LIFE = 10 * 24 * 60 * 60 * 1000;
function useFrecencySorting(data, options) {
  options = options || {};
  const keyOf = options.key || ((item) => item.id);
  const [visits, setVisits] = useCachedState("frecency-" + (options.namespace || "default"), {}, { cacheNamespace: "droppy-utils-frecency" });
  const score = (entry) => {
    if (!entry) return 0;
    return entry.frecency * Math.pow(0.5, (Date.now() - entry.lastVisited) / HALF_LIFE);
  };
  const sorted = React.useMemo(() => {
    const list = (data || []).slice();
    return list.sort((a, b) => {
      const sa = score(visits[keyOf(a)]);
      const sb = score(visits[keyOf(b)]);
      if (sa === 0 && sb === 0 && options.sortUnvisited) return options.sortUnvisited(a, b);
      return sb - sa;
    });
  }, [data, visits]);
  const visitItem = React.useCallback(async (item) => {
    const key = keyOf(item);
    setVisits((current) => {
      const entry = current[key];
      return Object.assign({}, current, { [key]: { lastVisited: Date.now(), frecency: score(entry) + 1 } });
    });
  }, []);
  const resetRanking = React.useCallback(async (item) => {
    const key = keyOf(item);
    setVisits((current) => { const next = Object.assign({}, current); delete next[key]; return next; });
  }, []);
  return { data: sorted, visitItem, resetRanking };
}

// ---------------------------------------------------------------- icons

// The "#droppy-favicon" mark has Droppy ask the site for the icon its pages
// declare (on this Mac, through its own link previews) before /favicon.ico;
// anything else that reads the source still gets a working URL.
function getFavicon(url, options) {
  options = options || {};
  let origin;
  try { origin = new URL(typeof url === "string" ? url : String(url)).origin; } catch (error) { return options.fallback || api.Icon.Link; }
  return { source: origin + "/favicon.ico#droppy-favicon", fallback: options.fallback || api.Icon.Link, mask: options.mask };
}

const AVATAR_COLORS = ["#DC829A", "#D64854", "#D47600", "#D36CDD", "#52A9E4", "#7871E8", "#70920F", "#43B93A", "#EB6B3E", "#26B795", "#D85A9B", "#A067DC", "#BD9500", "#5385D9"];
function svgURI(svg) { return "data:image/svg+xml;base64," + Buffer.from(svg).toString("base64"); }
function escapeXML(text) { return String(text).replace(/[<>&"']/g, (c) => ({ "<": "&lt;", ">": "&gt;", "&": "&amp;", '"': "&quot;", "'": "&apos;" }[c])); }

function getAvatarIcon(name, options) {
  options = options || {};
  const words = String(name || "").trim().split(/\s+/).filter(Boolean);
  const initials = (words.length > 1 ? words[0][0] + words[words.length - 1][0] : (words[0] || "?").slice(0, 2)).toUpperCase();
  const color = options.background || AVATAR_COLORS[parseInt(hash(name).slice(0, 6), 16) % AVATAR_COLORS.length];
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><circle cx="50" cy="50" r="50" fill="' + color + '"/>'
    + '<text x="50" y="50" dy="0.35em" text-anchor="middle" font-family="-apple-system, Helvetica" font-size="' + (initials.length > 1 ? 40 : 50) + '" font-weight="600" fill="#fff">' + escapeXML(initials) + "</text></svg>";
  return svgURI(svg);
}

function getProgressIcon(progress, color, options) {
  options = options || {};
  const value = Math.max(0, Math.min(1, Number(progress) || 0));
  const fill = typeof color === "string" && color.startsWith("#") ? color : "#FF6363";
  const background = options.background || "#888888";
  const opacity = options.backgroundOpacity === undefined ? 0.1 : options.backgroundOpacity;
  const angle = value * 2 * Math.PI;
  const x = 50 + 40 * Math.sin(angle);
  const y = 50 - 40 * Math.cos(angle);
  const largeArc = value > 0.5 ? 1 : 0;
  const slice = value >= 1
    ? '<circle cx="50" cy="50" r="40" fill="' + fill + '"/>'
    : value <= 0 ? "" : '<path d="M50 50 L50 10 A40 40 0 ' + largeArc + ' 1 ' + x.toFixed(2) + " " + y.toFixed(2) + ' Z" fill="' + fill + '"/>';
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><circle cx="50" cy="50" r="45" fill="none" stroke="' + background + '" stroke-opacity="' + opacity + '" stroke-width="10"/>' + slice + "</svg>";
  return svgURI(svg);
}

// ---------------------------------------------------------------- deeplinks

const DeeplinkType = { Extension: "extension", ScriptCommand: "script-command" };
function createDeeplink(options) {
  options = options || {};
  const query = [];
  const add = (name, value) => { if (value !== undefined && value !== null && value !== "") query.push(name + "=" + encodeURIComponent(value)); };
  if (options.type === DeeplinkType.ScriptCommand) {
    add("query", options.command);
    return "droppy://thunderstorm/search" + (query.length ? "?" + query.join("&") : "");
  }
  const owner = options.ownerOrAuthorName || api.environment.ownerOrAuthorName || "";
  const extension = options.extensionName || api.environment.extensionName;
  if (options.launchType) add("launchType", options.launchType);
  if (options.arguments) add("arguments", JSON.stringify(options.arguments));
  if (options.context) add("context", JSON.stringify(options.context));
  if (options.fallbackText) add("fallbackText", options.fallbackText);
  return "droppy://thunderstorm/extensions/" + encodeURIComponent(owner) + "/" + encodeURIComponent(extension) + "/" + encodeURIComponent(options.command)
    + (query.length ? "?" + query.join("&") : "");
}

// ---------------------------------------------------------------- caching a function

function withCache(fn, options) {
  options = options || {};
  const store = new api.Cache({ namespace: "droppy-utils-with-cache" });
  const wrapped = async (...args) => {
    const key = hash(String(fn) + stableKey(args));
    if (store.has(key)) {
      try {
        const entry = JSON.parse(store.get(key));
        const fresh = !options.maxAge || Date.now() - entry.time < options.maxAge;
        if (fresh && (!options.validate || options.validate(entry.value))) return entry.value;
      } catch (e) {}
    }
    const value = await fn(...args);
    store.set(key, JSON.stringify({ time: Date.now(), value }));
    return value;
  };
  wrapped.clearCache = () => store.clear();
  return wrapped;
}

// ---------------------------------------------------------------- AI

// The answer to `prompt` from `AI.ask` (Thunderstorm AI), asked again when
// the prompt or its options change and cancelled when a newer question
// replaces it. Streamed by default: `data` grows as the answer arrives.
function useAI(prompt, options) {
  options = options || {};
  const shouldStream = options.stream !== false;
  const [streamed, setStreamed] = React.useState("");
  const abortable = React.useRef(null);
  // `usePromise` reads its options again on every run, so the callbacks
  // are always the latest render's.
  const state = usePromise(
    async (prompt, creativity, model, stream) => {
      setStreamed("");
      const answer = api.AI.ask(prompt, {
        creativity, model,
        signal: abortable.current ? abortable.current.signal : undefined,
      });
      if (stream) answer.on("data", (chunk) => setStreamed((current) => current + chunk));
      return answer;
    },
    [prompt, options.creativity, options.model, shouldStream],
    {
      abortable,
      execute: options.execute,
      initialData: "",
      onData: options.onData,
      onError: options.onError,
      onWillExecute: options.onWillExecute,
      failureToastOptions: options.failureToastOptions,
    },
  );
  return {
    isLoading: state.isLoading,
    data: shouldStream && (state.isLoading || streamed) ? streamed : (state.data || ""),
    error: state.error,
    revalidate: state.revalidate,
    mutate: state.mutate,
  };
}

// ---------------------------------------------------------------- sign-in

class OAuthService {
  constructor(options) {
    this.client = options.client;
    this.clientId = options.clientId;
    this.scope = Array.isArray(options.scope) ? options.scope.join(" ") : options.scope;
    this.authorizeUrl = options.authorizeUrl;
    this.tokenUrl = options.tokenUrl;
    this.refreshTokenUrl = options.refreshTokenUrl;
    this.extraParameters = options.extraParameters;
    this.bodyEncoding = options.bodyEncoding || "json";
    this.personalAccessToken = options.personalAccessToken;
    this.onAuthorize = options.onAuthorize;
    this.tokenResponseParser = options.tokenResponseParser || ((response) => response);
    this.tokenRefreshResponseParser = options.tokenRefreshResponseParser || ((response) => response);
  }

  async authorize() {
    if (this.personalAccessToken) return this.personalAccessToken;
    if (!this.clientId || !this.authorizeUrl || !this.tokenUrl) {
      throw new Error("This sign-in goes through Raycast's own sign-in service, which Allie cannot use.");
    }
    const current = await this.client.getTokens();
    if (current && current.accessToken) {
      if (current.refreshToken && current.isExpired()) {
        const refreshed = await this.refreshTokens({ token: current.refreshToken });
        await this.client.setTokens(refreshed);
        return refreshed.access_token;
      }
      return current.accessToken;
    }
    const authRequest = await this.client.authorizationRequest({ endpoint: this.authorizeUrl, clientId: this.clientId, scope: this.scope, extraParameters: this.extraParameters });
    const { authorizationCode } = await this.client.authorize(authRequest);
    const tokens = await this.fetchTokens({ authRequest, authorizationCode });
    await this.client.setTokens(tokens);
    return tokens.access_token;
  }

  async post(url, fields) {
    const headers = { Accept: "application/json" };
    let body;
    if (this.bodyEncoding === "url-encoded") {
      headers["Content-Type"] = "application/x-www-form-urlencoded";
      body = new URLSearchParams(Object.entries(fields).filter(([, value]) => value !== undefined)).toString();
    } else {
      headers["Content-Type"] = "application/json";
      body = JSON.stringify(fields);
    }
    const response = await fetch(url, { method: "POST", headers, body });
    if (!response.ok) throw new Error("Sign-in failed: " + (response.statusText || response.status));
    return response.json();
  }

  async fetchTokens({ authRequest, authorizationCode }) {
    const response = await this.post(this.tokenUrl, {
      client_id: this.clientId, code: authorizationCode, code_verifier: authRequest.codeVerifier,
      grant_type: "authorization_code", redirect_uri: authRequest.redirectURI,
    });
    return this.tokenResponseParser(response);
  }

  async refreshTokens({ token }) {
    const response = await this.post(this.refreshTokenUrl || this.tokenUrl, { client_id: this.clientId, refresh_token: token, grant_type: "refresh_token" });
    const parsed = this.tokenRefreshResponseParser(response);
    if (!parsed.refresh_token) parsed.refresh_token = token;
    return parsed;
  }
}

// Ready-made providers. Without a client ID of the extension's own they
// would go through Raycast's sign-in service, which Droppy cannot use.
function provider(name, defaults) {
  return (options) => {
    options = options || {};
    const client = new api.OAuth.PKCEClient({
      redirectMethod: api.OAuth.RedirectMethod.Web,
      providerName: name, providerIcon: options.providerIcon, providerId: name.toLowerCase(), description: "Connect your " + name + " account",
    });
    return new OAuthService(Object.assign({ client }, defaults, options));
  };
}
OAuthService.github = provider("GitHub", { authorizeUrl: "https://github.com/login/oauth/authorize", tokenUrl: "https://github.com/login/oauth/access_token" });
OAuthService.google = provider("Google", { authorizeUrl: "https://accounts.google.com/o/oauth2/v2/auth", tokenUrl: "https://oauth2.googleapis.com/token", bodyEncoding: "url-encoded" });
OAuthService.linear = provider("Linear", { authorizeUrl: "https://linear.app/oauth/authorize", tokenUrl: "https://api.linear.app/oauth/token", bodyEncoding: "url-encoded" });
OAuthService.slack = provider("Slack", { authorizeUrl: "https://slack.com/oauth/v2/authorize", tokenUrl: "https://slack.com/api/oauth.v2.access", bodyEncoding: "url-encoded" });

let accessToken = null;
let accessTokenType = null;
let accessTokenError = null;
let accessTokenPromise = null;

function obtainAccessToken(options) {
  if (!accessTokenPromise) {
    accessTokenPromise = (async () => {
      try {
        if (options.personalAccessToken) {
          accessToken = options.personalAccessToken;
          accessTokenType = "personal";
        } else {
          accessToken = await (options.authorize ? options.authorize() : Promise.reject(new Error("Nothing to sign in with.")));
          accessTokenType = "oauth";
        }
        if (options.onAuthorize) await options.onAuthorize({ token: accessToken, type: accessTokenType });
      } catch (error) {
        accessTokenError = error;
      }
    })();
  }
  return accessTokenPromise;
}

function withAccessToken(options) {
  options = options || {};
  return (target) => {
    if (api.environment.commandMode === "no-view") {
      return async (props) => {
        await obtainAccessToken(options);
        if (accessTokenError) throw accessTokenError;
        return target(props);
      };
    }
    return function WithAccessToken(props) {
      if (accessTokenError) throw accessTokenError;
      if (!accessToken) throw obtainAccessToken(options);
      return h(target, props);
    };
  };
}

function getAccessToken() {
  if (!accessToken) throw new Error("getAccessToken must be used inside withAccessToken.");
  return { token: accessToken, type: accessTokenType };
}

module.exports = {
  showFailureToast, usePromise, useCachedPromise, useCachedState, useLocalStorage, useFetch, useStreamJSON,
  useExec, useSQL, executeSQL, runAppleScript, runPowerShellScript, FormValidation, useForm, useFrecencySorting,
  getFavicon, getAvatarIcon, getProgressIcon, DeeplinkType, createDeeplink, withCache, useAI,
  OAuthService, withAccessToken, getAccessToken,
};
Object.defineProperty(module.exports, "__esModule", { value: true });
"""#
}
