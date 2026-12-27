//! Tratamento das marcações MyBible e ligação de palavras ao dicionário.
use std::collections::HashMap;

/// Remove trechos inteiros, como <S>123</S> (Strong) e <f>a</f> (nota de rodapé).
fn remove_blocks(text: &str, open: &str, close: &str) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(start) = rest.find(open) {
        let Some(end) = rest[start..].find(close) else { break };
        out.push_str(&rest[..start]);
        rest = &rest[start + end + close.len()..];
    }
    out.push_str(rest);
    out
}

fn strip_tags(text: &str) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(start) = rest.find('<') {
        let Some(end) = rest[start..].find('>') else { break };
        out.push_str(&rest[..start]);
        rest = &rest[start + end + 1..];
    }
    out.push_str(rest);
    out
}

fn entity(name: &str) -> Option<char> {
    const NAMED: &[(&str, char)] = &[
        ("amp", '&'), ("lt", '<'), ("gt", '>'), ("quot", '"'), ("apos", '\''), ("nbsp", ' '),
        ("aacute", 'á'), ("eacute", 'é'), ("iacute", 'í'), ("oacute", 'ó'), ("uacute", 'ú'),
        ("agrave", 'à'), ("acirc", 'â'), ("ecirc", 'ê'), ("ocirc", 'ô'), ("atilde", 'ã'),
        ("otilde", 'õ'), ("ccedil", 'ç'), ("Aacute", 'Á'), ("Eacute", 'É'), ("Iacute", 'Í'),
        ("Oacute", 'Ó'), ("Uacute", 'Ú'), ("Acirc", 'Â'), ("Ecirc", 'Ê'), ("Atilde", 'Ã'),
        ("Ccedil", 'Ç'), ("copy", '©'), ("ldquo", '“'), ("rdquo", '”'), ("ndash", '–'), ("mdash", '—'),
    ];
    if let Some(number) = name.strip_prefix('#') {
        let code = match number.strip_prefix(['x', 'X']) {
            Some(hex) => u32::from_str_radix(hex, 16).ok()?,
            None => number.parse().ok()?,
        };
        return char::from_u32(code);
    }
    NAMED.iter().find(|(n, _)| *n == name).map(|(_, c)| *c)
}

fn unescape(text: &str) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(start) = rest.find('&') {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        let decoded = rest.find(';').filter(|end| *end <= 10).and_then(|end| Some((entity(&rest[1..end])?, end)));
        match decoded {
            Some((c, end)) => {
                out.push(c);
                rest = &rest[end + 1..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

pub fn clean(raw: &str) -> String {
    let text = remove_blocks(&remove_blocks(raw, "<S>", "</S>"), "<f>", "</f>");
    unescape(&strip_tags(&text))
}

/// Divide o versículo em (trecho, é fala de Jesus).
pub fn jesus_pieces(raw: &str) -> Vec<(String, bool)> {
    let mut pieces = Vec::new();
    let mut jesus = false;
    let mut rest = raw;
    loop {
        let tag = if jesus { "</J>" } else { "<J>" };
        match rest.find(tag) {
            Some(at) => {
                pieces.push((rest[..at].to_string(), jesus));
                rest = &rest[at + tag.len()..];
                jesus = !jesus;
            }
            None => {
                pieces.push((rest.to_string(), jesus));
                return pieces;
            }
        }
    }
}

const IGNORED: &str = "a o as os um uma e é de da do das dos em na no nas nos que se por para com sem sobre entre \
ao à às aos mas ou não eu tu ele ela eles elas nós vós me te lhe foi era há ai eis como mais seu sua seus suas";

/// "TERRA (1)" vira "terra"; "PRINCÍPIO, O" vira "princípio".
pub fn topic_key(topic: &str) -> String {
    let mut key = topic.trim().to_lowercase();
    if let Some(at) = key.rfind('(') {
        if key.ends_with(')') && key[at + 1..key.len() - 1].chars().all(|c| c.is_ascii_digit()) {
            key.truncate(at);
        }
    }
    let mut key = key.trim_end().to_string();
    for article in [", o", ", a", ", os", ", as"] {
        if let Some(base) = key.strip_suffix(article) {
            key = base.to_string();
            break;
        }
    }
    key
}

fn lookup(index: &HashMap<String, i64>, phrase: &str) -> Option<i64> {
    if let Some(id) = index.get(phrase) {
        return Some(*id);
    }
    for (ending, replacement) in [("ões", "ão"), ("ães", "ão"), ("es", ""), ("s", "")] {
        if let Some(base) = phrase.strip_suffix(ending) {
            if base.chars().count() > 2 {
                if let Some(id) = index.get(&format!("{base}{replacement}")) {
                    return Some(*id);
                }
            }
        }
    }
    None
}

/// Divide o texto em (trecho, verbete), ligando expressões de até três palavras.
pub fn link_segments(text: &str, index: &HashMap<String, i64>) -> Vec<(String, Option<i64>)> {
    let mut words: Vec<(usize, usize)> = Vec::new();
    let mut start = None;
    let mut chars = text.char_indices().peekable();
    while let Some((at, c)) = chars.next() {
        let inner_hyphen = c == '-' && start.is_some() && chars.peek().is_some_and(|(_, n)| n.is_alphabetic());
        if c.is_alphabetic() || inner_hyphen {
            start.get_or_insert(at);
        } else if let Some(from) = start.take() {
            words.push((from, at));
        }
    }
    if let Some(from) = start {
        words.push((from, text.len()));
    }

    let mut out = Vec::new();
    let (mut done, mut i) = (0, 0);
    while i < words.len() {
        let mut used = 1;
        for length in (1..=3.min(words.len() - i)).rev() {
            let (from, to) = (words[i].0, words[i + length - 1].1);
            let phrase = text[from..to].to_lowercase();
            if length == 1 && IGNORED.split_whitespace().any(|w| w == phrase) {
                continue;
            }
            if let Some(id) = lookup(index, &phrase) {
                out.push((text[done..from].to_string(), None));
                out.push((text[from..to].to_string(), Some(id)));
                done = to;
                used = length;
                break;
            }
        }
        i += used;
    }
    out.push((text[done..].to_string(), None));
    out.retain(|(t, _)| !t.is_empty());
    out
}

/// Cores simbólicas do MyBible (@green, @adjust(...)) não existem em CSS.
pub fn fix_style(style: &str) -> String {
    let mut out = String::new();
    let mut rest = style;
    while let Some(at) = rest.find('@') {
        let before = &rest[..at];
        let after = &rest[at + 1..];
        let name_len = after.find(|c: char| !c.is_ascii_alphabetic()).unwrap_or(after.len());
        out.push_str(before);
        if before.trim_end().ends_with(':') && name_len > 0 {
            let mut skip = name_len;
            if after[..name_len] == *"adjust" {
                skip = after.find(')').map_or(name_len, |p| p + 1);
            }
            out.push_str("inherit");
            rest = &after[skip..];
        } else {
            out.push('@');
            rest = after;
        }
    }
    out.push_str(rest);
    out
}

/// Substitui <!-- INCLUDE(x) --> pelo fragmento correspondente.
pub fn expand_includes(body: &str, fragment: impl Fn(&str) -> String) -> String {
    let mut out = String::new();
    let mut rest = body;
    while let Some(start) = rest.find("<!--") {
        let Some(length) = rest[start..].find("-->") else { break };
        out.push_str(&rest[..start]);
        let comment = &rest[start..start + length + 3];
        let inner = comment[4..comment.len() - 3].trim();
        match inner.strip_prefix("INCLUDE(").and_then(|s| s.strip_suffix(')')) {
            Some(name) => out.push_str(&fragment(name)),
            None => out.push_str(comment),
        }
        rest = &rest[start + length + 3..];
    }
    out.push_str(rest);
    out
}

/// Referências B: e S: ainda não são navegáveis.
pub fn remove_reference_links(html: &str) -> String {
    let mut out = html.to_string();
    for start in ["href='B:", "href=\"B:", "href='S:", "href=\"S:"] {
        let quote = &start[5..6];
        while let Some(at) = out.find(start) {
            let Some(end) = out[at + 6..].find(quote) else { break };
            out.replace_range(at..at + 6 + end + 1, "");
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn markup() {
        assert_eq!(clean("terra.<f>a</f><S>12</S> <i>luz</i> &amp; &#233;"), "terra. luz & é");
        assert_eq!(fix_style("a{color:@green;b:@adjust(@x,1)}@media x{}"), "a{color:inherit;b:inherit}@media x{}");
        assert_eq!(topic_key("TERRA (2)"), "terra");
        assert_eq!(remove_reference_links("<a href='B:10 1'>x</a>"), "<a >x</a>");
    }
}
