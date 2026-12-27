//! Acesso mínimo e somente leitura ao SQLite (no Windows, a winsqlite3.dll do próprio sistema).
use std::ffi::{c_char, c_double, c_int, c_void, CStr, CString};
use std::path::Path;

#[cfg_attr(windows, link(name = "winsqlite3", kind = "raw-dylib"))]
#[cfg_attr(not(windows), link(name = "libsqlite3.so.0", modifiers = "+verbatim"))]
extern "system" {
    fn sqlite3_open_v2(path: *const c_char, db: *mut *mut c_void, flags: c_int, vfs: *const c_char) -> c_int;
    fn sqlite3_close(db: *mut c_void) -> c_int;
    fn sqlite3_errmsg(db: *mut c_void) -> *const c_char;
    fn sqlite3_prepare_v2(db: *mut c_void, sql: *const c_char, len: c_int, stmt: *mut *mut c_void, tail: *mut *const c_char) -> c_int;
    fn sqlite3_bind_text(stmt: *mut c_void, index: c_int, text: *const c_char, len: c_int, destructor: isize) -> c_int;
    fn sqlite3_bind_int64(stmt: *mut c_void, index: c_int, value: i64) -> c_int;
    fn sqlite3_step(stmt: *mut c_void) -> c_int;
    fn sqlite3_finalize(stmt: *mut c_void) -> c_int;
    fn sqlite3_column_count(stmt: *mut c_void) -> c_int;
    fn sqlite3_column_type(stmt: *mut c_void, column: c_int) -> c_int;
    fn sqlite3_column_int64(stmt: *mut c_void, column: c_int) -> i64;
    fn sqlite3_column_double(stmt: *mut c_void, column: c_int) -> c_double;
    fn sqlite3_column_text(stmt: *mut c_void, column: c_int) -> *const u8;
    fn sqlite3_column_bytes(stmt: *mut c_void, column: c_int) -> c_int;
}

const OK: c_int = 0;
const ROW: c_int = 100;
const DONE: c_int = 101;
const READONLY: c_int = 1;
const TRANSIENT: isize = -1;

#[derive(Clone)]
pub enum Value {
    Null,
    Int(i64),
    Text(String),
}

impl Value {
    pub fn int(&self) -> i64 {
        match self {
            Value::Int(n) => *n,
            Value::Text(t) => t.parse().unwrap_or(0),
            Value::Null => 0,
        }
    }
    pub fn text(&self) -> String {
        match self {
            Value::Int(n) => n.to_string(),
            Value::Text(t) => t.clone(),
            Value::Null => String::new(),
        }
    }
}

pub struct Db(*mut c_void);

impl Drop for Db {
    fn drop(&mut self) {
        unsafe { sqlite3_close(self.0) };
    }
}

impl Db {
    pub fn open(path: &Path) -> Result<Db, String> {
        let path = CString::new(path.to_str().ok_or("Caminho inválido.")?).map_err(|_| "Caminho inválido.")?;
        let mut handle = std::ptr::null_mut();
        let code = unsafe { sqlite3_open_v2(path.as_ptr(), &mut handle, READONLY, std::ptr::null()) };
        let db = Db(handle); // fecha também em caso de erro
        if code == OK { Ok(db) } else { Err("Não foi possível abrir o módulo.".into()) }
    }

    fn error(&self) -> String {
        unsafe { CStr::from_ptr(sqlite3_errmsg(self.0)).to_string_lossy().into_owned() }
    }

    pub fn query(&self, sql: &str, params: &[Value]) -> Result<Vec<Vec<Value>>, String> {
        let sql = CString::new(sql).map_err(|_| "Consulta inválida.")?;
        let mut stmt = std::ptr::null_mut();
        if unsafe { sqlite3_prepare_v2(self.0, sql.as_ptr(), -1, &mut stmt, std::ptr::null_mut()) } != OK {
            return Err(self.error());
        }
        let mut rows = Vec::new();
        let result = unsafe {
            for (i, param) in params.iter().enumerate() {
                let index = i as c_int + 1;
                match param {
                    Value::Int(n) => sqlite3_bind_int64(stmt, index, *n),
                    Value::Text(t) => sqlite3_bind_text(stmt, index, t.as_ptr().cast(), t.len() as c_int, TRANSIENT),
                    Value::Null => OK,
                };
            }
            loop {
                match sqlite3_step(stmt) {
                    ROW => {
                        let row = (0..sqlite3_column_count(stmt)).map(|c| match sqlite3_column_type(stmt, c) {
                            1 => Value::Int(sqlite3_column_int64(stmt, c)),
                            2 => Value::Int(sqlite3_column_double(stmt, c) as i64),
                            5 => Value::Null,
                            _ => {
                                let data = sqlite3_column_text(stmt, c);
                                if data.is_null() {
                                    Value::Null
                                } else {
                                    let len = sqlite3_column_bytes(stmt, c) as usize;
                                    let bytes = std::slice::from_raw_parts(data, len);
                                    Value::Text(String::from_utf8_lossy(bytes).into_owned())
                                }
                            }
                        });
                        rows.push(row.collect());
                    }
                    DONE => break Ok(()),
                    _ => break Err(self.error()),
                }
            }
        };
        unsafe { sqlite3_finalize(stmt) };
        result.map(|_| rows)
    }
}
