/// Stream resolution: selects the best stream for a download task by calling
/// the plugin manager, caching the result, and refreshing only when the cached
/// URL has expired.
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::sync::atomic::Ordering;

use crate::api::downloader::types::ManagedTask;
use crate::api::downloader::utils::{
    current_unix_epoch_secs, guess_extension_from_url, normalize_quality, split_media_id,
    build_download_file_name,
};
use crate::api::plugin::commands::{ContentResolverCommand, PluginRequest, PluginResponse};
use crate::api::plugin::models::{Quality, StreamSource};
use crate::api::plugin::plugin::PluginManager;

/// Seconds before a stream's stated expiry at which we consider it too close to
/// use. This prevents starting a download with a URL that will expire mid-flight.
const EXPIRY_MARGIN_SECS: u64 = 60;

/// Return `true` if `stream` has a non-empty HTTPS/HTTP URL and is not expired
/// (with a safety margin of [`EXPIRY_MARGIN_SECS`]).
pub fn is_stream_usable(stream: &StreamSource) -> bool {
    let url = stream.url.trim();
    if url.is_empty() || !(url.starts_with("http://") || url.starts_with("https://")) {
        return false;
    }
    if let Some(expires_at) = stream.expires_at {
        let now = current_unix_epoch_secs();
        if expires_at <= now + EXPIRY_MARGIN_SECS {
            return false;
        }
    }
    true
}

fn parse_format_field(format: &str, name: &str) -> u32 {
    for part in format.split(';') {
        let mut iter = part.splitn(2, '=');
        let key = iter.next().map(str::trim).unwrap_or("");
        if key.eq_ignore_ascii_case(name) {
            if let Some(val) = iter.next() {
                if let Ok(parsed) = val.trim().parse::<u32>() {
                    return parsed;
                }
            }
        }
    }
    0
}

fn parse_resolution(stream: &StreamSource) -> (u32, u32) {
    (
        parse_format_field(&stream.format, "bits"),
        parse_format_field(&stream.format, "rate"),
    )
}

/// Pick the best stream from `streams` given a quality preference string.
/// Falls back to progressively wider selections before giving up.
pub fn select_best_stream(streams: &[StreamSource], preference: &str) -> Option<StreamSource> {
    let normalized = normalize_quality(preference);
    let usable: Vec<&StreamSource> = streams.iter().filter(|s| is_stream_usable(s)).collect();
    if usable.is_empty() {
        return None;
    }

    if normalized == "Lossless" || normalized == "Hi-Res" {
        let lossless: Vec<&StreamSource> = usable
            .iter()
            .copied()
            .filter(|s| s.quality == Quality::Lossless)
            .collect();
        if !lossless.is_empty() {
            if normalized == "Lossless" {
                let mut best_standard: Option<(&StreamSource, i64, i64)> = None;
                let mut best_hi_res: Option<(&StreamSource, u32, u32)> = None;
                for s in &lossless {
                    let (bits, rate) = parse_resolution(s);
                    let hi_res = bits >= 24 && rate > 48_000;
                    if !hi_res {
                        let r = rate as i64;
                        let b = bits as i64;
                        if best_standard.map_or(true, |(_, br, bb)| {
                            r > br || (r == br && b > bb)
                        }) {
                            best_standard = Some((*s, r, b));
                        }
                    } else if best_hi_res.map_or(true, |(_, br, bb)| {
                        rate < br || (rate == br && bits < bb)
                    }) {
                        best_hi_res = Some((*s, rate, bits));
                    }
                }
                if let Some((s, _, _)) = best_standard {
                    return Some(s.clone());
                }
                if let Some((s, _, _)) = best_hi_res {
                    return Some(s.clone());
                }
            } else {
                let mut best_hi_res: Option<(&StreamSource, u32, u32)> = None;
                let mut best_fallback: Option<(&StreamSource, i64, i64)> = None;
                for s in &lossless {
                    let (bits, rate) = parse_resolution(s);
                    let hi_res = bits >= 24 && rate > 48_000;
                    if hi_res {
                        if best_hi_res.map_or(true, |(_, br, bb)| {
                            rate > br || (rate == br && bits > bb)
                        }) {
                            best_hi_res = Some((*s, rate, bits));
                        }
                    } else {
                        let r = rate as i64;
                        let b = bits as i64;
                        if best_fallback.map_or(true, |(_, br, bb)| {
                            r > br || (r == br && b > bb)
                        }) {
                            best_fallback = Some((*s, r, b));
                        }
                    }
                }
                if let Some((s, _, _)) = best_hi_res {
                    return Some(s.clone());
                }
                if let Some((s, _, _)) = best_fallback {
                    return Some(s.clone());
                }
            }
            return Some(lossless[0].clone());
        }
    }

    let priority: &[Quality] = match normalized {
        "Low" => &[Quality::Low, Quality::Medium, Quality::High, Quality::Lossless],
        "High" | "Lossless" | "Hi-Res" => {
            &[Quality::Lossless, Quality::High, Quality::Medium, Quality::Low]
        }
        _ => &[Quality::Medium, Quality::High, Quality::Low, Quality::Lossless],
    };

    for &quality in priority {
        if let Some(s) = usable.iter().find(|s| s.quality == quality) {
            return Some((*s).clone());
        }
    }
    // Last resort: any usable stream regardless of quality.
    Some(usable[0].clone())
}

/// Resolve the best stream for `task_id`, using the cached stream when still
/// valid or fetching a fresh one from the plugin manager otherwise.
///
/// Also derives and stores `file_name` / `target_path` on first successful
/// resolution so the rest of the pipeline always has a non-empty target.
///
/// Returns `Err` if the task was cancelled while waiting on the plugin call.
pub async fn resolve_stream(
    task: &Arc<Mutex<ManagedTask>>,
    plugin_manager: &PluginManager,
) -> Result<StreamSource, String> {
    // 1. Return cached stream if it is still usable.
    {
        let guard = task.lock().map_err(|_| "Task mutex poisoned".to_string())?;
        if guard.cancel_requested.load(Ordering::Acquire) {
            return Err("Task was cancelled during stream resolution".to_string());
        }
        if let Some(cached) = &guard.persisted.selected_stream {
            if is_stream_usable(cached) {
                return Ok(cached.clone());
            }
        }
    }

    // 2. Need a fresh stream – read the fields we need under a short lock.
    let (track, preference) = {
        let guard = task.lock().map_err(|_| "Task mutex poisoned".to_string())?;
        (guard.persisted.track.clone(), guard.persisted.preferred_quality.clone())
    };

    // 3. Fetch from plugin manager (this is async and may take time).
    let stream = if let Some((plugin_id, local_id)) = split_media_id(&track.id) {
        let response = plugin_manager
            .handle_plugin_request(
                &plugin_id,
                PluginRequest::ContentResolver(ContentResolverCommand::GetStreams {
                    id: local_id,
                }),
            )
            .await
            .map_err(|e| e.to_string())?;

        let streams = match response {
            PluginResponse::Streams(s) => s,
            _ => return Err("Unexpected plugin response for GetStreams".to_string()),
        };

        select_best_stream(&streams, &preference)
            .ok_or_else(|| format!("No usable streams returned for '{}'", track.title))?
    } else if let Some(url) = track.url.clone() {
        // Direct URL track (not a plugin-managed ID).
        if url.starts_with("http://") || url.starts_with("https://") {
            StreamSource {
                url: url.clone(),
                quality: Quality::High,
                format: guess_extension_from_url(None, &url),
                headers: None,
                expires_at: None,
            }
        } else {
            return Err(format!("Invalid direct URL for '{}'", track.title));
        }
    } else {
        return Err(format!("No stream source available for '{}'", track.title));
    };

    // 4. Check for cancellation again before mutating the task (avoids a race
    //    where the user cancelled while the plugin call was in flight).
    {
        let guard = task.lock().map_err(|_| "Task mutex poisoned".to_string())?;
        if guard.cancel_requested.load(Ordering::Acquire) {
            return Err("Task was cancelled during stream resolution".to_string());
        }
    }

    // 5. Persist the resolved stream and derive file name / target path if not set.
    {
        let mut guard = task.lock().map_err(|_| "Task mutex poisoned".to_string())?;
        guard.persisted.selected_stream = Some(stream.clone());

        if guard.persisted.file_name.is_empty() || guard.persisted.target_path.is_empty() {
            let ext = guess_extension_from_url(
                Some(&stream.format),
                &stream.url,
            );
            let file_name = build_download_file_name(&guard.persisted.track, &ext);
            let target_path = Path::new(&guard.persisted.download_dir)
                .join(&file_name)
                .to_string_lossy()
                .into_owned();
            guard.persisted.file_name = file_name;
            guard.persisted.target_path = target_path;
        }
    }

    Ok(stream)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn src(url: &str, quality: Quality, format: &str) -> StreamSource {
        StreamSource {
            url: url.to_string(),
            quality,
            format: format.to_string(),
            headers: None,
            expires_at: None,
        }
    }

    #[test]
    fn normalize_quality_preserves_lossless_and_hires() {
        assert_eq!(normalize_quality("Lossless"), "Lossless");
        assert_eq!(normalize_quality("hi-res"), "Hi-Res");
        assert_eq!(normalize_quality("320 kbps"), "High");
        assert_eq!(normalize_quality("Low"), "Low");
        assert_eq!(normalize_quality("unknown"), "Medium");
    }

    #[test]
    fn select_best_stream_handles_lossless_and_hires() {
        let high = src("https://example.org/high", Quality::High, "aac");
        let cd = src("https://example.org/cd", Quality::Lossless, "flac");
        let hd96 = src(
            "https://example.org/hd96",
            Quality::Lossless,
            "flac;bits=24;rate=96000",
        );
        let hd192 = src(
            "https://example.org/hd192",
            Quality::Lossless,
            "flac;bits=24;rate=192000",
        );

        assert_eq!(
            select_best_stream(&[hd96.clone(), cd.clone(), high.clone()], "Lossless")
                .unwrap()
                .url,
            cd.url
        );
        assert_eq!(
            select_best_stream(&[hd192.clone(), hd96.clone(), high.clone()], "Lossless")
                .unwrap()
                .url,
            hd96.url
        );
        assert_eq!(
            select_best_stream(&[cd.clone(), hd96.clone(), hd192.clone()], "Hi-Res")
                .unwrap()
                .url,
            hd192.url
        );
        assert_eq!(
            select_best_stream(&[cd.clone(), high.clone()], "Hi-Res")
                .unwrap()
                .url,
            cd.url
        );

        let cd24 = src(
            "https://example.org/cd24",
            Quality::Lossless,
            "flac;bits=24;rate=44100",
        );
        let cd16 = src(
            "https://example.org/cd16",
            Quality::Lossless,
            "flac;bits=16;rate=44100",
        );
        let hd96_32 = src(
            "https://example.org/hd96-32",
            Quality::Lossless,
            "flac;bits=32;rate=96000",
        );
        assert_eq!(
            select_best_stream(&[cd16, cd24.clone()], "Lossless")
                .unwrap()
                .url,
            cd24.url
        );
        assert_eq!(
            select_best_stream(&[hd96_32, hd96.clone()], "Lossless")
                .unwrap()
                .url,
            hd96.url
        );
    }
}

