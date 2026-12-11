use std::cmp::Ordering;

pub fn parse_numeric_tuple(raw: &str) -> Result<Vec<u64>, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("empty version component".to_string());
    }
    let mut parts = Vec::new();
    for seg in trimmed.split('.') {
        if seg.is_empty() || !seg.bytes().all(|b| b.is_ascii_digit()) {
            return Err(format!("uncomparable version segment: {raw}"));
        }
        let parsed = seg
            .parse::<u64>()
            .map_err(|_| format!("version segment overflow: {raw}"))?;
        parts.push(parsed);
    }
    Ok(parts)
}

fn cmp_tuples(a: &[u64], b: &[u64]) -> Ordering {
    let max_len = a.len().max(b.len());
    for i in 0..max_len {
        let av = *a.get(i).unwrap_or(&0);
        let bv = *b.get(i).unwrap_or(&0);
        match av.cmp(&bv) {
            Ordering::Equal => continue,
            non_eq => return non_eq,
        }
    }
    Ordering::Equal
}

pub fn compare_app_versions(
    ver_a: &str,
    build_a: &str,
    ver_b: &str,
    build_b: &str,
) -> Result<Ordering, String> {
    let va = parse_numeric_tuple(ver_a)?;
    let vb = parse_numeric_tuple(ver_b)?;
    let ord = cmp_tuples(&va, &vb);
    if ord != Ordering::Equal {
        return Ok(ord);
    }
    let ba = parse_numeric_tuple(build_a)?;
    let bb = parse_numeric_tuple(build_b)?;
    Ok(cmp_tuples(&ba, &bb))
}
