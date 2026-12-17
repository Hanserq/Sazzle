use super::office_engine::read_plain_text;
use crate::models::{SummaryContent, SummaryFact, SummaryResponse};
use crate::settings::load_settings;
use std::collections::{HashMap, HashSet};
use std::path::Path;

fn split_sentences(text: &str) -> Vec<String> {
    let mut list = Vec::new();
    let mut cur = String::new();
    for ch in text.chars() {
        cur.push(ch);
        if matches!(ch, '.' | '!' | '?' | '\n') && cur.trim().len() >= 25 {
            let trimmed = cur.trim().to_string();
            if !trimmed.is_empty() {
                list.push(trimmed);
            }
            cur.clear();
        }
    }
    let tail = cur.trim().to_string();
    if tail.len() >= 15 {
        list.push(tail);
    }
    list
}

fn extractive_summary(name: &str, kind: &str, text: &str) -> SummaryContent {
    let sentences = split_sentences(text);
    let mut freq: HashMap<String, usize> = HashMap::new();
    for s in &sentences {
        for w in s
            .to_lowercase()
            .split(|c: char| !c.is_alphanumeric())
            .filter(|w| w.len() >= 4)
        {
            *freq.entry(w.to_string()).or_default() += 1;
        }
    }

    let mut ranked: Vec<(usize, f64)> = sentences
        .iter()
        .enumerate()
        .map(|(i, s)| {
            let words: Vec<&str> = s
                .split(|c: char| !c.is_alphanumeric())
                .filter(|w| w.len() >= 4)
                .collect();
            let score: f64 = words
                .iter()
                .map(|w| *freq.get(&w.to_lowercase()).unwrap_or(&1) as f64)
                .sum::<f64>()
                / (words.len().max(5) as f64).sqrt();
            (i, score)
        })
        .collect();
    ranked.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));

    let mut picked_indices: Vec<usize> = ranked.iter().take(6).map(|(i, _)| *i).collect();
    picked_indices.sort();
    let points: Vec<String> = picked_indices
        .iter()
        .filter_map(|i| sentences.get(*i).cloned())
        .collect();

    let mut top_words: Vec<(String, usize)> = freq.into_iter().collect();
    top_words.sort_by(|a, b| b.1.cmp(&a.1));
    let keywords: Vec<String> = top_words.into_iter().take(5).map(|(w, _)| w).collect();

    let tldr = points
        .first()
        .cloned()
        .unwrap_or_else(|| "Document ready for Q&A and inspection.".to_string());

    let mut facts = Vec::new();
    let words_count = text.split_whitespace().count();
    facts.push(SummaryFact {
        label: "Word Count".to_string(),
        value: words_count.to_string(),
    });
    facts.push(SummaryFact {
        label: "Lines".to_string(),
        value: text.lines().count().to_string(),
    });

    let mut seen_actions: HashSet<&str> = HashSet::new();
    let actions: Vec<String> = sentences
        .iter()
        .filter(|s| {
            let l = s.to_lowercase();
            (l.contains("must ") || l.contains("should ") || l.contains("todo") || l.contains("next"))
                && seen_actions.insert(s.as_str())
        })
        .take(3)
        .cloned()
        .collect();

    SummaryContent {
        doc_type: kind.to_string(),
        title: format!("Summary of {name}"),
        tldr,
        points: if points.is_empty() {
            vec![text.chars().take(240).collect()]
        } else {
            points
        },
        facts,
        actions,
        keywords,
        questions: vec![
            "What are the key takeaways?".to_string(),
            "What numbers or deadlines appear?".to_string(),
        ],
    }
}

pub async fn summarize_file(path_str: &str, client_text: Option<String>, page_count: Option<usize>) -> Result<SummaryResponse, String> {
    let path = Path::new(path_str);
    let name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("Document")
        .to_string();
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("txt")
        .to_uppercase();

    let text = match client_text {
        Some(t) if !t.trim().is_empty() => t,
        _ => read_plain_text(path)?,
    };
    let peek_sentences: Vec<String> = split_sentences(&text).into_iter().take(3).collect();

    let settings = load_settings();
    if !settings.ai_endpoint.trim().is_empty() {
        if let Ok(summary) = try_ollama(&settings.ai_endpoint, &settings.ai_model, &name, &text).await {
            return Ok(SummaryResponse {
                name,
                kind: ext,
                pages: page_count,
                raw_text: text,
                peek_sentences,
                engine_used: format!("Ollama ({})", settings.ai_model),
                summary,
            });
        }
    }

    let summary = extractive_summary(&name, &ext, &text);
    Ok(SummaryResponse {
        name,
        kind: ext,
        pages: page_count,
        raw_text: text,
        peek_sentences,
        engine_used: "Built-in Offline Extractive".to_string(),
        summary,
    })
}

async fn try_ollama(endpoint: &str, model: &str, name: &str, text: &str) -> Result<SummaryContent, String> {
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(20))
        .build()
        .map_err(|e| e.to_string())?;
    let excerpt: String = text.chars().take(6000).collect();
    let prompt = format!(
        "Summarize \"{name}\" in JSON with keys: docType, title, tldr, points (array of 3-5 short strings), facts (array of {{label, value}}), actions (array), keywords (array of 3-5 strings), questions (array of 2 strings). Text:\n{excerpt}"
    );
    let body = serde_json::json!({
        "model": model,
        "prompt": prompt,
        "stream": false,
        "format": "json"
    });
    let resp = client
        .post(format!("{}/api/generate", endpoint.trim_end_matches('/')))
        .json(&body)
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err("Ollama request failed".to_string());
    }
    let val: serde_json::Value = resp.json().await.map_err(|e| e.to_string())?;
    let raw_json = val.get("response").and_then(|r| r.as_str()).ok_or("No response")?;
    serde_json::from_str::<SummaryContent>(raw_json).map_err(|e| e.to_string())
}

pub async fn answer_question(raw_text: &str, question: &str) -> String {
    let settings = load_settings();
    if !settings.ai_endpoint.trim().is_empty() {
        if let Ok(client) = reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(20))
            .build()
        {
            let excerpt: String = raw_text.chars().take(6000).collect();
            let body = serde_json::json!({
                "model": settings.ai_model,
                "prompt": format!("Answer briefly in 1-4 sentences using only this text.\nQuestion: {question}\n\nText:\n{excerpt}"),
                "stream": false
            });
            if let Ok(resp) = client
                .post(format!("{}/api/generate", settings.ai_endpoint.trim_end_matches('/')))
                .json(&body)
                .send()
                .await
            {
                if let Ok(val) = resp.json::<serde_json::Value>().await {
                    if let Some(ans) = val.get("response").and_then(|v| v.as_str()) {
                        return ans.trim().to_string();
                    }
                }
            }
        }
    }
    let q_words: Vec<String> = question
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.len() >= 3)
        .map(String::from)
        .collect();
    let mut best: Vec<(usize, String)> = split_sentences(raw_text)
        .into_iter()
        .map(|s| {
            let low = s.to_lowercase();
            let hits = q_words.iter().filter(|w| low.contains(w.as_str())).count();
            (hits, s)
        })
        .filter(|(hits, _)| *hits > 0)
        .collect();
    best.sort_by(|a, b| b.0.cmp(&a.0));
    if best.is_empty() {
        "No matching excerpt found in the document text.".to_string()
    } else {
        best.into_iter()
            .take(3)
            .map(|(_, s)| s)
            .collect::<Vec<_>>()
            .join(" ")
    }
}
