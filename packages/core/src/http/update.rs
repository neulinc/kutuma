//! Added by Neulinc: the web requests of Kutuma's update check.
//!
//! Dart's `HttpClient` only trusts the root certificates that Windows has already stored, and Windows
//! stores many of them only when one of its own programs first needs them. This client verifies
//! certificates through the system itself, as a browser does.

use std::io::Write;
use std::path::Path;
use std::time::Duration;

const TIMEOUT: Duration = Duration::from_secs(30);

/// `proxy` is the URL of the proxy to use; without it the server is dialed directly.
fn client(proxy: Option<&str>) -> anyhow::Result<reqwest::Client> {
    let _ = rustls::crypto::ring::default_provider().install_default();

    let mut builder = reqwest::Client::builder()
        .user_agent("Kutuma")
        .connect_timeout(TIMEOUT)
        .read_timeout(TIMEOUT)
        // The caller decides which proxy applies.
        .no_proxy();
    if let Some(proxy) = proxy {
        builder = builder.proxy(reqwest::Proxy::all(proxy)?);
    }
    Ok(builder.build()?)
}

/// Returns the status and the body, which may not be larger than `max_bytes`.
pub async fn fetch(
    url: &str,
    accept: Option<&str>,
    proxy: Option<&str>,
    max_bytes: usize,
) -> anyhow::Result<(u16, Vec<u8>)> {
    let mut request = client(proxy)?.get(url).timeout(TIMEOUT);
    if let Some(accept) = accept {
        request = request.header("Accept", accept);
    }
    let mut response = request.send().await?;
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await? {
        anyhow::ensure!(body.len() + chunk.len() <= max_bytes, "The answer is too large");
        body.extend_from_slice(&chunk);
    }
    Ok((response.status().as_u16(), body))
}

/// Writes the file at `url` to `path`. Fails if it is larger than `max_bytes`.
pub async fn download(
    url: &str,
    path: &Path,
    proxy: Option<&str>,
    max_bytes: u64,
    mut on_progress: impl FnMut(u64),
) -> anyhow::Result<()> {
    let mut response = client(proxy)?.get(url).send().await?;
    anyhow::ensure!(
        response.status().is_success(),
        "Status {} for {url}",
        response.status().as_u16()
    );

    let mut file = std::fs::File::create(path)?;
    let mut received = 0u64;
    while let Some(chunk) = response.chunk().await? {
        received += chunk.len() as u64;
        anyhow::ensure!(received <= max_bytes, "The file is larger than expected");
        file.write_all(&chunk)?;
        on_progress(received);
    }
    file.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    use std::net::TcpListener;

    /// Answers one request with `body` and returns the URL and what was asked for.
    fn serve(body: &'static [u8]) -> (String, std::thread::JoinHandle<String>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/file", listener.local_addr().unwrap());
        let request = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut buffer = [0u8; 2048];
            let length = stream.read(&mut buffer).unwrap();
            let head = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                body.len()
            );
            stream.write_all(head.as_bytes()).unwrap();
            let _ = stream.write_all(body);
            String::from_utf8_lossy(&buffer[..length]).into_owned()
        });
        (url, request)
    }

    #[tokio::test]
    async fn fetches_within_the_limit() {
        let (url, _) = serve(b"hello");
        assert_eq!(fetch(&url, None, None, 5).await.unwrap(), (200, b"hello".to_vec()));
        let (url, _) = serve(b"hello");
        assert!(fetch(&url, None, None, 4).await.is_err());
    }

    #[tokio::test]
    async fn downloads_to_a_file_and_stops_at_the_limit() {
        let path = std::env::temp_dir().join(format!("kutuma-update-test-{}", uuid::Uuid::new_v4()));
        let mut received = 0;
        let (url, _) = serve(b"installer");
        download(&url, &path, None, 9, |n| received = n).await.unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), b"installer");
        assert_eq!(received, 9);

        let (url, _) = serve(b"installer");
        assert!(download(&url, &path, None, 8, |_| {}).await.is_err());
        std::fs::remove_file(&path).unwrap();
    }

    #[tokio::test]
    async fn goes_through_the_given_proxy() {
        let (proxy, request) = serve(b"via proxy");
        let proxy = proxy.trim_end_matches("/file");
        let (_, body) = fetch("http://example.invalid/x", None, Some(proxy), 100).await.unwrap();
        assert_eq!(body, b"via proxy");
        assert!(request.join().unwrap().starts_with("GET http://example.invalid/x "));
    }

    /// Needs the internet: `cargo test --features full -- --ignored github`.
    #[tokio::test]
    #[ignore]
    async fn reaches_github_with_the_certificates_of_the_system() {
        let url = "https://api.github.com/repos/neulinc/kutuma/releases/latest";
        let (status, body) = fetch(url, None, None, 1_000_000).await.unwrap();
        assert_eq!(status, 200);
        assert!(!body.is_empty());

        let path = std::env::temp_dir().join(format!("kutuma-update-test-{}", uuid::Uuid::new_v4()));
        let url = "https://github.com/neulinc/kutuma/releases/download/v0.1.1/Kutuma-0.1.1-windows-x86-64-setup.exe.sig";
        download(url, &path, None, 64, |_| {}).await.unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().len(), 64);
        std::fs::remove_file(&path).unwrap();
    }
}
