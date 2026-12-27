"""Spirit's Sword para Windows: servidor local (só biblioteca padrão) + interface no navegador."""
import datetime, json, os, re, secrets, shutil, sqlite3, subprocess, sys, threading, time, unicodedata, webbrowser
from contextlib import closing
from html import unescape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

VERSION = "0.1.0"
HERE = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
BUNDLED_THEMES = HERE / "themes" if (HERE / "themes").is_dir() else HERE.parent / "MyBibleMP" / "Resources" / "Themes"
DATA = Path(os.environ.get("SPIRITS_SWORD_DATA") or Path(os.environ.get("APPDATA", Path.home())) / "SpiritsSword")
MODULES, THEMES = DATA / "modules", DATA / "themes"
TOKEN = secrets.token_urlsafe(24)
MAX_UPLOAD = 500 * 1024 * 1024
KINDS = {"commentaries": "commentary", "dictionary": "dictionary", "devotions": "devotional"}
IGNORED = set("a o as os um uma e é de da do das dos em na no nas nos que se por para com sem sobre entre ao à às aos "
              "mas ou não eu tu ele ela eles elas nós vós me te lhe foi era há ai eis como mais seu sua seus suas".split())
last_ping = time.monotonic()
state_lock = threading.Lock()


def query(path, sql, args=()):
    uri = Path(path).resolve().as_uri() + "?mode=ro"
    with closing(sqlite3.connect(uri, uri=True)) as db:
        return db.execute(sql, args).fetchall()


def inspect(path):
    tables = {r[0].lower() for r in query(path, "SELECT name FROM sqlite_master WHERE type IN ('table','view')")}
    if "info" not in tables:
        raise ValueError("Não é um módulo MyBible.")
    info = dict(query(path, "SELECT name, value FROM info"))
    if {"verses", "books"} <= tables:
        kind = "bible"
    else:
        kind = next((k for t, k in KINDS.items() if t in tables), None)
        if not kind:
            raise ValueError("Tipo de módulo não suportado.")
    return {"id": Path(path).name, "kind": kind, "title": info.get("description") or Path(path).stem}


def library():
    found = []
    for path in MODULES.iterdir():
        try:
            found.append(inspect(path))
        except (ValueError, sqlite3.Error, OSError):
            pass
    return sorted(found, key=lambda m: m["title"].lower())


def module_path(module_id):
    path = MODULES / Path(module_id).name
    if not path.is_file():
        raise ValueError("Módulo não encontrado.")
    return path


def theme_files():
    files = {}
    for folder in (BUNDLED_THEMES, THEMES):
        if folder.is_dir():
            for path in folder.glob("*.theme.json"):
                files[path.name[:-len(".theme.json")]] = path
    return files


def install(name, source):
    """Valida o arquivo temporário e o move para a biblioteca."""
    name = re.sub(r"[^\w .()+-]", "_", Path(name).name).strip(" .") or "modulo"
    if name.lower().endswith(".json"):
        theme = json.loads(source.read_text("utf-8-sig"))
        if "bibleTextAppearance" not in theme:
            raise ValueError("Tema inválido.")
        stem = name[:-len(".theme.json")] if name.lower().endswith(".theme.json") else Path(name).stem
        source.replace(THEMES / (stem + ".theme.json"))
        return {"kind": "theme", "title": stem}
    if not name.lower().endswith((".sqlite3", ".sqlite", ".db")):
        raise ValueError("Envie um módulo .SQLite3 (descompactado) ou um tema .theme.json.")
    inspect(source)
    target = MODULES / name
    if target.exists() and target.read_bytes() != source.read_bytes():
        target = MODULES / f"{target.stem}-{secrets.token_hex(3)}{target.suffix}"
    source.replace(target)
    return inspect(target)


def clean(raw):
    text = re.sub(r"<S>\d+</S>|<f>.*?</f>", "", raw or "")
    return unescape(re.sub(r"<[^>]+>", "", text))


def normalize(text):
    return unicodedata.normalize("NFC", text).lower()


topic_cache = {}


def topic_index(path):
    key = (str(path), path.stat().st_mtime)
    if key not in topic_cache:
        index = {}
        for rowid, topic in query(path, "SELECT rowid, topic FROM dictionary ORDER BY rowid"):
            name = re.sub(r"\s*\(\d+\)$|,\s*(o|a|os|as)$", "", normalize(topic or ""))
            index.setdefault(name, rowid)
        topic_cache[key] = index
    return topic_cache[key]


def lookup(index, phrase):
    if phrase in index:
        return index[phrase]
    for ending, repl in (("ões", "ão"), ("ães", "ão"), ("es", ""), ("s", "")):
        if phrase.endswith(ending) and len(phrase) > len(ending) + 2:
            found = index.get(phrase[:-len(ending)] + repl)
            if found:
                return found
    return None


def link_segments(text, index):
    """Divide o texto em [trecho, id_do_verbete_ou_null]."""
    words = list(re.finditer(r"[^\W\d_]+(?:-[^\W\d_]+)*", text))
    out, done, i = [], 0, 0
    while i < len(words):
        used = 1
        for length in range(min(3, len(words) - i), 0, -1):
            start, end = words[i].start(), words[i + length - 1].end()
            phrase = normalize(text[start:end])
            if length == 1 and phrase in IGNORED:
                continue
            topic = lookup(index, phrase)
            if topic:
                out += [[text[done:start], None], [text[start:end], topic]]
                done, used = end, length
                break
        i += used
    out.append([text[done:], None])
    return [s for s in out if s[0]]


def verses(bible, book, chapter, dictionary):
    index = topic_index(module_path(dictionary)) if dictionary else {}
    result = []
    for number, raw in query(module_path(bible),
                             "SELECT verse, text FROM verses WHERE book_number=? AND chapter=? ORDER BY verse",
                             (book, chapter)):
        parts, jesus = [], False
        for piece in re.split(r"(</?J>)", raw or ""):
            if piece in ("<J>", "</J>"):
                jesus = piece == "<J>"
                continue
            parts += [{"t": t, "topic": topic, "jesus": jesus} for t, topic in link_segments(clean(piece), index)]
        result.append({"verse": number, "parts": parts})
    return result


def page(path, body):
    """HTML de um módulo, com estilo e imagens embutidos. É exibido em iframe sem scripts."""
    info = dict(query(path, "SELECT name, value FROM info"))
    style = re.sub(r":\s*@(adjust\([^)]*\)|[A-Za-z]+)", ":inherit", info.get("html_style") or "")

    def fragment(match):
        try:
            rows = query(path, "SELECT fragment FROM content_fragments WHERE id=?", (match.group(1),))
        except sqlite3.Error:
            rows = []
        return rows[0][0] if rows else ""

    body = re.sub(r"<!--\s*INCLUDE\((.*?)\)\s*-->", fragment, body or "")
    body = re.sub(r"href\s*=\s*(['\"])[BS]:.*?\1", "", body)  # referências ainda não navegáveis
    return ("<!DOCTYPE html><meta charset='utf-8'><style>body{font-family:'Segoe UI',sans-serif;color:#111;"
            "background:#fff;margin:14px}img,table{max-width:100%;height:auto}" + style + "</style>" + body)


def today(last_day):
    date = datetime.date.today()
    if last_day >= 366:  # o dia 60 é reservado para 29/02
        date = date.replace(year=2000)
    return min(date.timetuple().tm_yday, last_day)


def api(route, q):
    get = lambda key, default="": q.get(key, [default])[0]
    if route == "state":
        saved = DATA / "state.json"
        return json.loads(saved.read_text("utf-8")) if saved.is_file() else {}
    if route == "library":
        return {"version": VERSION, "modules": library(), "themes": sorted(theme_files(), key=str.lower)}
    if route == "theme":
        path = theme_files().get(get("name"))
        return json.loads(path.read_text("utf-8-sig")) if path else {}
    path = module_path(get("module"))
    if route == "books":
        return query(path, "SELECT b.book_number, b.short_name, b.long_name, MAX(v.chapter) FROM books b "
                           "JOIN verses v ON v.book_number=b.book_number GROUP BY b.book_number ORDER BY b.book_number")
    if route == "verses":
        return verses(get("module"), int(get("book")), int(get("chapter")), get("dictionary"))
    if route == "search":
        term = get("q").replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        rows = query(path, "SELECT v.book_number, b.short_name, v.chapter, v.verse, v.text FROM verses v JOIN books b "
                           "ON b.book_number=v.book_number WHERE v.text LIKE ? ESCAPE '\\' "
                           "ORDER BY v.book_number, v.chapter, v.verse LIMIT 250", (f"%{term}%",))
        return [[*r[:4], clean(r[4])] for r in rows]
    if route == "comments":
        book, chapter = int(get("book")), int(get("chapter"))
        rows = query(path, "SELECT rowid, chapter_number_from, verse_number_from, text FROM commentaries "
                           "WHERE book_number=? AND chapter_number_from<=? AND "
                           "MAX(COALESCE(chapter_number_to,0), chapter_number_from)>=? "
                           "ORDER BY chapter_number_from, verse_number_from, rowid",
                     (book, chapter, 0 if chapter == 1 else chapter))
        return [{"label": "Introdução ao livro" if not c else f"{c}:{v}" if v else f"Capítulo {c}",
                 "preview": clean(t[:600].replace("</p>", " "))[:160], "html": page(path, t)}
                for _, c, v, t in rows]
    if route == "topics":
        return query(path, "SELECT rowid, topic FROM dictionary ORDER BY rowid")
    if route == "definition":
        rows = query(path, "SELECT topic, definition FROM dictionary WHERE rowid=?", (int(get("id")),))
        return {"title": rows[0][0], "html": page(path, rows[0][1])}
    if route == "devotion":
        last = int(query(path, "SELECT MAX(day) FROM devotions")[0][0] or 1)
        day = min(max(int(get("day") or today(last)), 1), last)
        rows = query(path, "SELECT devotion FROM devotions WHERE day=?", (day,))
        return {"day": day, "last": last, "today": today(last),
                "html": page(path, "<hr>".join(r[0] for r in rows) or "Sem texto para este dia.")}
    raise ValueError("Rota desconhecida.")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):  # o .exe sem console não tem stderr
        pass

    def send(self, status, body, kind="application/json; charset=utf-8"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def reply(self, value, status=200):
        self.send(status, json.dumps(value, ensure_ascii=False).encode())

    def allowed(self):
        """Só aceita a própria interface: host local e token secreto."""
        host = f"127.0.0.1:{self.server.server_port}"
        return self.headers.get("Host") == host and secrets.compare_digest(self.headers.get("X-Token", ""), TOKEN)

    def do_GET(self):
        global last_ping
        url = urlsplit(self.path)
        if url.path == "/":
            return self.send(200, (HERE / "ui.html").read_bytes(), "text/html; charset=utf-8")
        if not self.allowed():
            return self.reply({"error": "Acesso negado."}, 403)
        last_ping = time.monotonic()
        try:
            self.reply(True if url.path == "/api/ping" else api(url.path.removeprefix("/api/"), parse_qs(url.query)))
        except Exception as error:
            self.reply({"error": str(error)}, 400)

    def do_POST(self):
        if not self.allowed():
            return self.reply({"error": "Acesso negado."}, 403)
        url = urlsplit(self.path)
        q = parse_qs(url.query)
        temporary = DATA / f"upload-{secrets.token_hex(6)}"
        try:
            if url.path == "/api/quit":
                self.reply(True)
                threading.Thread(target=self.server.shutdown).start()
            elif url.path == "/api/state":
                size = int(self.headers.get("Content-Length", 0))
                if not 0 < size <= 5_000_000:
                    raise ValueError("Preferências inválidas.")
                value = json.loads(self.rfile.read(size))
                with state_lock:
                    temporary.write_text(json.dumps(value), "utf-8")
                    temporary.replace(DATA / "state.json")
                self.reply(True)
            elif url.path == "/api/remove":
                module_path(q["module"][0]).unlink()
                self.reply(True)
            elif url.path == "/api/import":
                size = int(self.headers.get("Content-Length", 0))
                if not 0 < size <= MAX_UPLOAD:
                    raise ValueError("Arquivo vazio ou grande demais.")
                with temporary.open("wb") as out:
                    while size > 0:
                        chunk = self.rfile.read(min(size, 1 << 20))
                        if not chunk:
                            raise ValueError("Envio interrompido.")
                        out.write(chunk)
                        size -= len(chunk)
                self.reply(install(q["name"][0], temporary))
            else:
                self.reply({"error": "Rota desconhecida."}, 404)
        except Exception as error:
            self.reply({"error": str(error)}, 400)
        finally:
            temporary.unlink(missing_ok=True)


def open_window(url):
    """Abre como janela de aplicativo no Edge; se não houver, usa o navegador padrão."""
    for base in ("PROGRAMFILES(X86)", "PROGRAMFILES"):
        edge = Path(os.environ.get(base, "")) / "Microsoft/Edge/Application/msedge.exe"
        if os.environ.get(base) and edge.is_file():
            subprocess.Popen([str(edge), f"--app={url}"])
            return
    webbrowser.open(url)


def main():
    for folder in (MODULES, THEMES):
        folder.mkdir(parents=True, exist_ok=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    url = f"http://127.0.0.1:{server.server_port}/#{TOKEN}"

    def watchdog():  # encerra se a janela foi fechada
        while time.monotonic() - last_ping < 600:
            time.sleep(15)
        server.shutdown()

    threading.Thread(target=watchdog, daemon=True).start()
    if "--no-browser" in sys.argv:
        print(url, flush=True)
    else:
        open_window(url)
    server.serve_forever()


if __name__ == "__main__":
    main()
