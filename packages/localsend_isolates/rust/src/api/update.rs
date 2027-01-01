//! Added by Neulinc: Kutuma's update requests, see `localsend::http::update`.

use crate::frb_generated::StreamSink;

pub struct UpdateResponse {
    pub status: u16,
    pub body: Vec<u8>,
}

pub async fn update_fetch(
    url: String,
    accept: Option<String>,
    proxy: Option<String>,
    max_bytes: u32,
) -> anyhow::Result<UpdateResponse> {
    let (status, body) = localsend::http::update::fetch(
        &url,
        accept.as_deref(),
        proxy.as_deref(),
        max_bytes as usize,
    )
    .await?;
    Ok(UpdateResponse { status, body })
}

/// Reports the number of bytes received so far. Failures are errors on the stream, as
/// flutter_rust_bridge discards the result of functions taking a [StreamSink].
pub async fn update_download(
    sink: StreamSink<u64>,
    url: String,
    path: String,
    proxy: Option<String>,
    max_bytes: u64,
) {
    let mut reported = 0u64;
    let result = localsend::http::update::download(
        &url,
        std::path::Path::new(&path),
        proxy.as_deref(),
        max_bytes,
        |received| {
            // Not every chunk: a hundred reports are enough for a progress bar.
            if received - reported >= max_bytes / 100 || received == max_bytes {
                reported = received;
                let _ = sink.add(received);
            }
        },
    )
    .await;
    if let Err(err) = result {
        let _ = sink.add_error(err);
    }
}
