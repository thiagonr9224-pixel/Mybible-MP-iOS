//! Spirit's Sword para Windows: servidor local sem dependências + interface no navegador.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod sqlite;
mod text;

use sqlite::{Db, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime};

const UI: &str = include_str!("../ui.html");
const MAX_UPLOAD: u64 = 500 * 1024 * 1024;
const THEMES: &[(&str, &str)] = &[
    ("E-paper2", include_str!("../../MyBibleMP/Resources/Themes/E-paper2.theme.json")),
    ("Golden Compact", include_str!("../../MyBibleMP/Resources/Themes/Golden Compact.theme.json")),
    ("Jeans", include_str!("../../MyBibleMP/Resources/Themes/Jeans.theme.json")),
    ("Red Bus", include_str!("../../MyBibleMP/Resources/Themes/Red Bus.theme.json")),
    ("Turquoise", include_str!("../../MyBibleMP/Resources/Themes/Turquoise.theme.json")),
];

enum Json {
    Bool(bool),
    Int(i64),
    Str(String),
    Arr(Vec<Json>),
    Obj(Vec<(&'static str, Json)>),
    Null,
}

fn s(text: impl Into<String>) -> Json {
    Json::Str(text.into())
}

fn quote(text: &str, out: &mut String) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            c if (c as u32) < 32 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}

impl Json {
    fn write(&self, out: &mut String) {
        match self {
            Json::Null => out.push_str("null"),
            Json::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
            Json::Int(n) => out.push_str(&n.to_string()),
            Json::Str(t) => quote(t, out),
            Json::Arr(items) => {
                out.push('[');
                for (i, item) in items.iter().enumerate() {
                    if i > 0 { out.push(','); }
                    item.write(out);
                }
                out.push(']');
            }
            Json::Obj(fields) => {
                out.push('{');
                for (i, (key, value)) in fields.iter().enumerate() {
                    if i > 0 { out.push(','); }
                    quote(key, out);
                    out.push(':');
                    value.write(out);
                }
                out.push('}');
            }
        }
    }
    fn to_text(&self) -> String {
        let mut out = String::new();
        self.write(&mut out);
        out
    }
}

type Index = Arc<HashMap<String, i64>>;

struct App {
    data: PathBuf,
    token: String,
    host: String,
    started: Instant,
    last_ping: AtomicU64,
    topics: Mutex<HashMap<(PathBuf, SystemTime), Index>>,
    write_lock: Mutex<()>,
}

struct Module {
    id: String,
    kind: &'static str,
    title: String,
}

impl Module {
    fn json(&self) -> Json {
        Json::Obj(vec![("id", s(&self.id)), ("kind", s(self.kind)), ("title", s(&self.title))])
    }
}

fn inspect(path: &Path) -> Result<Module, String> {
    let db = Db::open(path)?;
    let tables: Vec<String> = db
        .query("SELECT name FROM sqlite_master WHERE type IN ('table','view')", &[])?
        .iter().map(|r| r[0].text().to_lowercase()).collect();
    let has = |name: &str| tables.iter().any(|t| t == name);
    if !has("info") {
        return Err("Não é um módulo MyBible.".into());
    }
    let kind = if has("verses") && has("books") {
        "bible"
    } else if has("commentaries") {
        "commentary"
    } else if has("dictionary") {
        "dictionary"
    } else if has("devotions") {
        "devotional"
    } else {
        return Err("Tipo de módulo não suportado.".into());
    };
    let title = db.query("SELECT value FROM info WHERE name='description'", &[])?
        .first().map(|r| r[0].text()).filter(|t| !t.is_empty())
        .unwrap_or_else(|| path.file_stem().unwrap_or_default().to_string_lossy().into_owned());
    let id = path.file_name().unwrap_or_default().to_string_lossy().into_owned();
    Ok(Module { id, kind, title })
}

impl App {
    fn modules_dir(&self) -> PathBuf { self.data.join("modules") }
    fn themes_dir(&self) -> PathBuf { self.data.join("themes") }

    fn module_path(&self, id: &str) -> Result<PathBuf, String> {
        // Só nomes de arquivo simples: impede sair da pasta de módulos.
        let path = self.modules_dir().join(id);
        if id.contains(['/', '\\', ':']) || !path.is_file() {
            return Err("Módulo não encontrado.".into());
        }
        Ok(path)
    }

    fn library(&self) -> Json {
        let mut modules: Vec<Module> = fs::read_dir(self.modules_dir()).into_iter().flatten().flatten()
            .filter_map(|e| inspect(&e.path()).ok()).collect();
        modules.sort_by_key(|m| m.title.to_lowercase());
        let mut themes: Vec<String> = THEMES.iter().map(|t| t.0.to_string()).collect();
        for entry in fs::read_dir(self.themes_dir()).into_iter().flatten().flatten() {
            if let Some(name) = entry.file_name().to_string_lossy().strip_suffix(".theme.json") {
                themes.push(name.to_string());
            }
        }
        themes.sort_by_key(|t| t.to_lowercase());
        themes.dedup();
        Json::Obj(vec![
            ("version", s(env!("CARGO_PKG_VERSION"))),
            ("modules", Json::Arr(modules.iter().map(Module::json).collect())),
            ("themes", Json::Arr(themes.into_iter().map(Json::Str).collect())),
        ])
    }

    fn theme(&self, name: &str) -> String {
        let imported = (!name.contains(['/', '\\', ':']))
            .then(|| fs::read_to_string(self.themes_dir().join(format!("{name}.theme.json"))).ok())
            .flatten();
        let text = imported.or_else(|| THEMES.iter().find(|t| t.0 == name).map(|t| t.1.to_string()));
        text.map_or("{}".into(), |t| t.trim_start_matches('\u{feff}').to_string())
    }

    fn topic_index(&self, path: PathBuf) -> Result<Index, String> {
        let modified = fs::metadata(&path).and_then(|m| m.modified()).map_err(|e| e.to_string())?;
        let key = (path, modified);
        let mut cache = self.topics.lock().map_err(|_| "Erro interno.")?;
        if let Some(index) = cache.get(&key) {
            return Ok(index.clone());
        }
        let mut index = HashMap::new();
        for row in Db::open(&key.0)?.query("SELECT rowid, topic FROM dictionary ORDER BY rowid", &[])? {
            index.entry(text::topic_key(&row[1].text())).or_insert(row[0].int());
        }
        let index = Arc::new(index);
        cache.insert(key, index.clone());
        Ok(index)
    }

    fn api(&self, route: &str, q: &HashMap<String, String>) -> Result<String, String> {
        let get = |key: &str| q.get(key).map(String::as_str).unwrap_or("");
        let number = |key: &str| Value::Int(get(key).parse().unwrap_or(0));
        match route {
            "ping" => return Ok("true".into()),
            "library" => return Ok(self.library().to_text()),
            "theme" => return Ok(self.theme(get("name"))),
            "state" => return Ok(fs::read_to_string(self.data.join("state.json")).unwrap_or_else(|_| "{}".into())),
            _ => {}
        }
        let path = self.module_path(get("module"))?;
        let db = Db::open(&path)?;
        let result = match route {
            "books" => Json::Arr(db.query(
                "SELECT b.book_number, b.short_name, b.long_name, MAX(v.chapter) FROM books b JOIN verses v \
                 ON v.book_number=b.book_number GROUP BY b.book_number ORDER BY b.book_number", &[])?
                .iter().map(|r| Json::Arr(vec![Json::Int(r[0].int()), s(r[1].text()), s(r[2].text()), Json::Int(r[3].int())])).collect()),
            "verses" => {
                let index = if get("dictionary").is_empty() {
                    Index::default()
                } else {
                    self.topic_index(self.module_path(get("dictionary"))?)?
                };
                let rows = db.query("SELECT verse, text FROM verses WHERE book_number=? AND chapter=? ORDER BY verse",
                                    &[number("book"), number("chapter")])?;
                Json::Arr(rows.iter().map(|r| {
                    let mut parts = Vec::new();
                    for (piece, jesus) in text::jesus_pieces(&r[1].text()) {
                        for (t, topic) in text::link_segments(&text::clean(&piece), &index) {
                            parts.push(Json::Obj(vec![("t", Json::Str(t)),
                                ("topic", topic.map_or(Json::Null, Json::Int)), ("jesus", Json::Bool(jesus))]));
                        }
                    }
                    Json::Obj(vec![("verse", Json::Int(r[0].int())), ("parts", Json::Arr(parts))])
                }).collect())
            }
            "search" => {
                let term = get("q").replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_");
                let rows = db.query(
                    "SELECT v.book_number, b.short_name, v.chapter, v.verse, v.text FROM verses v JOIN books b \
                     ON b.book_number=v.book_number WHERE v.text LIKE ? ESCAPE '\\' \
                     ORDER BY v.book_number, v.chapter, v.verse LIMIT 250", &[Value::Text(format!("%{term}%"))])?;
                Json::Arr(rows.iter().map(|r| Json::Arr(vec![Json::Int(r[0].int()), s(r[1].text()),
                    Json::Int(r[2].int()), Json::Int(r[3].int()), s(text::clean(&r[4].text()))])).collect())
            }
            "comments" => {
                let chapter: i64 = get("chapter").parse().unwrap_or(1);
                let first = if chapter == 1 { 0 } else { chapter };
                let rows = db.query(
                    "SELECT chapter_number_from, verse_number_from, text FROM commentaries WHERE book_number=? \
                     AND chapter_number_from<=? AND MAX(COALESCE(chapter_number_to,0), chapter_number_from)>=? \
                     ORDER BY chapter_number_from, verse_number_from, rowid",
                    &[number("book"), Value::Int(chapter), Value::Int(first)])?;
                Json::Arr(rows.iter().map(|r| {
                    let (c, v, body) = (r[0].int(), r[1].int(), r[2].text());
                    let label = match (c, v) {
                        (0, _) => "Introdução ao livro".to_string(),
                        (c, 0) => format!("Capítulo {c}"),
                        (c, v) => format!("{c}:{v}"),
                    };
                    let start: String = body.chars().take(600).collect();
                    let preview: String = text::clean(&start.replace("</p>", " ")).chars().take(160).collect();
                    Json::Obj(vec![("label", Json::Str(label)), ("preview", Json::Str(preview)), ("html", s(page(&db, &body)))])
                }).collect())
            }
            "topics" => Json::Arr(db.query("SELECT rowid, topic FROM dictionary ORDER BY rowid", &[])?
                .iter().map(|r| Json::Arr(vec![Json::Int(r[0].int()), s(r[1].text())])).collect()),
            "definition" => {
                let rows = db.query("SELECT topic, definition FROM dictionary WHERE rowid=?", &[number("id")])?;
                let row = rows.first().ok_or("Verbete não encontrado.")?;
                Json::Obj(vec![("title", s(row[0].text())), ("html", s(page(&db, &row[1].text())))])
            }
            "devotion" => {
                let last = db.query("SELECT MAX(day) FROM devotions", &[])?.first().map_or(1, |r| r[0].int()).max(1);
                // A interface informa o dia local: "leap" (ano bissexto) ou "doy" (ano corrente).
                let today: i64 = get(if last >= 366 { "leap" } else { "doy" }).parse().unwrap_or(1);
                let today = today.clamp(1, last);
                let day = get("day").parse().unwrap_or(today).clamp(1, last);
                let rows = db.query("SELECT devotion FROM devotions WHERE day=?", &[Value::Int(day)])?;
                let mut body = rows.iter().map(|r| r[0].text()).collect::<Vec<_>>().join("<hr>");
                if body.is_empty() { body = "Sem texto para este dia.".into(); }
                Json::Obj(vec![("day", Json::Int(day)), ("last", Json::Int(last)), ("today", Json::Int(today)), ("html", s(page(&db, &body)))])
            }
            _ => return Err("Rota desconhecida.".into()),
        };
        Ok(result.to_text())
    }

    /// Valida o arquivo temporário e o move para a biblioteca.
    fn install(&self, name: &str, source: &Path) -> Result<String, String> {
        let name = Path::new(name).file_name().unwrap_or_default().to_string_lossy();
        let name: String = name.chars()
            .map(|c| if c.is_alphanumeric() || " .()+-_".contains(c) { c } else { '_' }).collect();
        let name = name.trim_matches([' ', '.']).to_string();
        let lower = name.to_lowercase();
        let io = |e: std::io::Error| e.to_string();
        if lower.ends_with(".json") {
            let theme = fs::read_to_string(source).map_err(io)?;
            if !theme.contains("\"bibleTextAppearance\"") {
                return Err("Tema inválido.".into());
            }
            let cut = if lower.ends_with(".theme.json") { ".theme.json".len() } else { ".json".len() };
            let stem = &name[..name.len() - cut];
            fs::rename(source, self.themes_dir().join(format!("{stem}.theme.json"))).map_err(io)?;
            return Ok(Json::Obj(vec![("kind", s("theme")), ("title", s(stem))]).to_text());
        }
        if ![".sqlite3", ".sqlite", ".db"].iter().any(|e| lower.ends_with(e)) {
            return Err("Envie um módulo .SQLite3 (descompactado) ou um tema .theme.json.".into());
        }
        inspect(source)?;
        let mut target = self.modules_dir().join(&name);
        if target.exists() && fs::read(&target).map_err(io)? != fs::read(source).map_err(io)? {
            let (stem, extension) = name.rsplit_once('.').unwrap_or((&name, "SQLite3"));
            target = self.modules_dir().join(format!("{stem}-{}.{extension}", &random_token()[..6]));
        }
        fs::rename(source, &target).map_err(io)?;
        Ok(inspect(&target)?.json().to_text())
    }

    fn post(&self, route: &str, q: &HashMap<String, String>, body: &mut impl Read, size: u64) -> Result<String, String> {
        let get = |key: &str| q.get(key).map(String::as_str).unwrap_or("");
        let io = |e: std::io::Error| e.to_string();
        match route {
            "quit" => Ok("true".into()),
            "remove" => fs::remove_file(self.module_path(get("module"))?).map(|_| "true".into()).map_err(io),
            "state" | "import" => {
                let limit = if route == "state" { 5_000_000 } else { MAX_UPLOAD };
                if size == 0 || size > limit {
                    return Err("Arquivo vazio ou grande demais.".into());
                }
                let _guard = self.write_lock.lock().map_err(|_| "Erro interno.")?;
                let temporary = self.data.join(format!("upload-{}", &random_token()[..12]));
                let result = (|| {
                    let mut file = fs::File::create(&temporary).map_err(io)?;
                    if std::io::copy(&mut body.take(size), &mut file).map_err(io)? != size {
                        return Err("Envio interrompido.".to_string());
                    }
                    drop(file);
                    if route == "state" {
                        fs::rename(&temporary, self.data.join("state.json")).map_err(io)?;
                        Ok("true".to_string())
                    } else {
                        self.install(get("name"), &temporary)
                    }
                })();
                let _ = fs::remove_file(&temporary);
                result
            }
            _ => Err("Rota desconhecida.".into()),
        }
    }
}

/// HTML de um módulo, com estilo e imagens embutidos. É exibido em iframe sem scripts.
fn page(db: &Db, body: &str) -> String {
    let style = db.query("SELECT value FROM info WHERE name='html_style'", &[]).ok()
        .and_then(|r| r.first().map(|r| r[0].text())).unwrap_or_default();
    let body = text::expand_includes(body, |name| {
        db.query("SELECT fragment FROM content_fragments WHERE id=?", &[Value::Text(name.into())]).ok()
            .and_then(|r| r.first().map(|r| r[0].text())).unwrap_or_default()
    });
    format!("<!DOCTYPE html><meta charset='utf-8'><style>body{{font-family:'Segoe UI',sans-serif;color:#111;\
             background:#fff;margin:14px}}img,table{{max-width:100%;height:auto}}{}</style>{}",
            text::fix_style(&style), text::remove_reference_links(&body))
}

fn random_bytes() -> [u8; 24] {
    let mut bytes = [0u8; 24];
    #[cfg(windows)]
    {
        #[link(name = "bcrypt", kind = "raw-dylib")]
        extern "system" {
            fn BCryptGenRandom(algorithm: *mut std::ffi::c_void, buffer: *mut u8, length: u32, flags: u32) -> i32;
        }
        // 2 = gerador preferido do sistema.
        let status = unsafe { BCryptGenRandom(std::ptr::null_mut(), bytes.as_mut_ptr(), bytes.len() as u32, 2) };
        assert!(status == 0, "sem gerador aleatório");
    }
    #[cfg(not(windows))]
    fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut bytes)).expect("sem gerador aleatório");
    bytes
}

fn random_token() -> String {
    random_bytes().iter().map(|b| format!("{b:02x}")).collect()
}

fn decode(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        let hex = (bytes[i] == b'%').then(|| value.get(i + 1..i + 3)).flatten()
            .and_then(|h| u8::from_str_radix(h, 16).ok());
        match hex {
            Some(byte) => { out.push(byte); i += 3; }
            None => { out.push(if bytes[i] == b'+' { b' ' } else { bytes[i] }); i += 1; }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn respond(stream: &mut TcpStream, status: &str, kind: &str, body: &[u8]) -> std::io::Result<()> {
    write!(stream, "HTTP/1.1 {status}\r\nContent-Type: {kind}; charset=utf-8\r\nContent-Length: {}\r\n\
                    Cache-Control: no-store\r\nConnection: close\r\n\r\n", body.len())?;
    stream.write_all(body)
}

fn handle(app: &App, mut stream: TcpStream) -> std::io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(30)))?;
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut head = (&mut reader).take(64 * 1024); // limita o tamanho dos cabeçalhos
    let mut line = String::new();
    head.read_line(&mut line)?;
    let mut first = line.split_whitespace();
    let (method, target) = (first.next().unwrap_or("").to_string(), first.next().unwrap_or("").to_string());
    let mut headers = HashMap::new();
    loop {
        let mut header = String::new();
        if head.read_line(&mut header)? == 0 || header.trim().is_empty() { break; }
        if let Some((name, value)) = header.split_once(':') {
            headers.insert(name.trim().to_lowercase(), value.trim().to_string());
        }
    }
    let (path, query) = target.split_once('?').unwrap_or((&target, ""));
    if method == "GET" && path == "/" {
        return respond(&mut stream, "200 OK", "text/html", UI.as_bytes());
    }
    // Só a própria interface: host local (contra DNS rebinding) e token secreto.
    if headers.get("host") != Some(&app.host) || headers.get("x-token") != Some(&app.token) {
        return respond(&mut stream, "403 Forbidden", "application/json", br#"{"error":"Acesso negado."}"#);
    }
    app.last_ping.store(app.started.elapsed().as_secs(), Ordering::Relaxed);
    let q: HashMap<String, String> = query.split('&').filter_map(|p| p.split_once('='))
        .map(|(k, v)| (decode(k), decode(v))).collect();
    let route = path.strip_prefix("/api/").unwrap_or("");
    let size = headers.get("content-length").and_then(|v| v.parse().ok()).unwrap_or(0);
    let result = if method == "POST" { app.post(route, &q, &mut reader, size) } else { app.api(route, &q) };
    match result {
        Ok(body) => respond(&mut stream, "200 OK", "application/json", body.as_bytes())?,
        Err(error) => {
            let body = Json::Obj(vec![("error", Json::Str(error))]).to_text();
            respond(&mut stream, "400 Bad Request", "application/json", body.as_bytes())?;
        }
    }
    if method == "POST" && route == "quit" {
        stream.flush()?;
        std::process::exit(0);
    }
    Ok(())
}

/// Abre como janela de aplicativo no Edge; se não houver, usa o navegador padrão.
fn open_window(url: &str) {
    if cfg!(windows) {
        for base in ["ProgramFiles(x86)", "ProgramFiles"] {
            if let Ok(folder) = std::env::var(base) {
                let edge = Path::new(&folder).join("Microsoft/Edge/Application/msedge.exe");
                if edge.is_file() && std::process::Command::new(edge).arg(format!("--app={url}")).spawn().is_ok() {
                    return;
                }
            }
        }
        let _ = std::process::Command::new("explorer").arg(url).spawn();
    } else {
        let _ = std::process::Command::new("xdg-open").arg(url).spawn();
    }
}

fn main() -> std::io::Result<()> {
    let data = std::env::var_os("SPIRITS_SWORD_DATA").map(PathBuf::from).unwrap_or_else(|| {
        let base = std::env::var_os("APPDATA").or_else(|| std::env::var_os("HOME")).unwrap_or_default();
        Path::new(&base).join("SpiritsSword")
    });
    fs::create_dir_all(data.join("modules"))?;
    fs::create_dir_all(data.join("themes"))?;
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let port = listener.local_addr()?.port();
    let app = Arc::new(App {
        data,
        token: random_token(),
        host: format!("127.0.0.1:{port}"),
        started: Instant::now(),
        last_ping: AtomicU64::new(0),
        topics: Mutex::default(),
        write_lock: Mutex::default(),
    });
    let url = format!("http://127.0.0.1:{port}/#{}", app.token);
    let watched = app.clone();
    std::thread::spawn(move || loop {
        // Encerra se a janela foi fechada há mais de 10 minutos.
        std::thread::sleep(Duration::from_secs(15));
        if watched.started.elapsed().as_secs() > watched.last_ping.load(Ordering::Relaxed) + 600 {
            std::process::exit(0);
        }
    });
    if std::env::args().any(|a| a == "--no-browser") {
        println!("{url}");
    } else {
        open_window(&url);
    }
    for stream in listener.incoming().flatten() {
        let app = app.clone();
        std::thread::spawn(move || {
            let _ = handle(&app, stream);
        });
    }
    Ok(())
}
