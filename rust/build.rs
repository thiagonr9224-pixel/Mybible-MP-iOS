fn main() {
    // Embute o ícone no .exe (somente no Windows com o linker da Microsoft).
    println!("cargo:rerun-if-changed=icon.res");
    if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
        println!("cargo:rustc-link-arg-bins={dir}\\icon.res");
    }
}
