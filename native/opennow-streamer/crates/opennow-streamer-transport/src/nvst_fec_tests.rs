use super::*;

/// The byte-at-a-time reconstruction this crate shipped before it used partial sums, kept as the
/// reference the current one must match.
fn reference_reconstruct(
    shards: &mut [Option<Vec<u8>>],
    data_shards: usize,
    parity_shards: usize,
    shard_len: usize,
) -> Result<(), ()> {
    if data_shards == 0
        || parity_shards == 0
        || data_shards + parity_shards > u8::MAX as usize
        || shards.len() != data_shards + parity_shards
    {
        return Err(());
    }
    let missing = (0..data_shards)
        .filter(|&index| shards[index].is_none())
        .collect::<Vec<_>>();
    let parity_rows = (0..parity_shards)
        .filter(|&index| shards[data_shards + index].is_some())
        .take(missing.len())
        .collect::<Vec<_>>();
    if parity_rows.len() != missing.len() {
        return Err(());
    }
    let mut matrix = Vec::new();
    let mut recovered = Vec::new();
    for &parity_index in &parity_rows {
        let mut coefficients = Vec::new();
        let mut bytes = shards[data_shards + parity_index].clone().ok_or(())?;
        bytes.resize(shard_len, 0);
        for (data_index, known) in shards[..data_shards].iter().enumerate() {
            let coefficient =
                nvst_cauchy_coefficient(data_index, parity_index, parity_shards).ok_or(())?;
            match known {
                Some(known) => {
                    let known_len = known.len().min(shard_len);
                    gf256_axpy(&mut bytes[..known_len], &known[..known_len], coefficient);
                }
                None => coefficients.push(coefficient),
            }
        }
        matrix.push(coefficients);
        recovered.push(bytes);
    }
    for column in 0..missing.len() {
        let pivot = (column..missing.len())
            .find(|&row| matrix[row][column] != 0)
            .ok_or(())?;
        matrix.swap(column, pivot);
        recovered.swap(column, pivot);
        let inverse = gf256_inverse(matrix[column][column]).ok_or(())?;
        gf256_scale(&mut matrix[column], inverse);
        gf256_scale(&mut recovered[column], inverse);
        let (pivot_row, pivot_shard) = (matrix[column].clone(), recovered[column].clone());
        for row in (0..missing.len()).filter(|&row| row != column) {
            let factor = matrix[row][column];
            gf256_axpy(&mut matrix[row], &pivot_row, factor);
            gf256_axpy(&mut recovered[row], &pivot_shard, factor);
        }
    }
    for (data_index, bytes) in missing.into_iter().zip(recovered) {
        shards[data_index] = Some(bytes);
    }
    Ok(())
}

/// Compares both reconstructions, and the original data when `lost` is recoverable.
fn check_block(
    random: &mut fastrand::Rng,
    data_shards: usize,
    parity_shards: usize,
    shard_len: usize,
    lost: &[usize],
) {
    let mut original = (0..data_shards)
        .map(|_| (0..shard_len).map(|_| random.u8(..)).collect::<Vec<_>>())
        .collect::<Vec<_>>();
    // The sender may end a block with a shorter shard; parity covers it as if zero padded.
    let last_len = random.usize(0..=shard_len);
    original[data_shards - 1].truncate(last_len);

    let mut shards = original.iter().cloned().map(Some).collect::<Vec<_>>();
    if data_shards + parity_shards <= u8::MAX as usize {
        for parity_index in 0..parity_shards {
            let mut parity = vec![0; shard_len];
            for (data_index, source) in original.iter().enumerate() {
                let coefficient = nvst_cauchy_coefficient(data_index, parity_index, parity_shards)
                    .expect("Cauchy coefficient");
                gf256_axpy(&mut parity[..source.len()], source, coefficient);
            }
            shards.push(Some(parity));
        }
    } else {
        shards.resize(data_shards + parity_shards, Some(vec![0; shard_len]));
    }
    for &index in lost {
        shards[index] = None;
    }

    let context = format!("{data_shards}+{parity_shards} x {shard_len}, lost {lost:?}");
    let borrowed = shards.iter().map(Option::as_deref).collect::<Vec<_>>();
    let actual = reconstruct_nvst_cauchy_data(&borrowed, data_shards, parity_shards, shard_len);
    let mut expected = shards.clone();
    match reference_reconstruct(&mut expected, data_shards, parity_shards, shard_len) {
        Ok(()) => {
            let actual = actual.expect(&context);
            let lost_data = (0..data_shards).filter(|&index| shards[index].is_none());
            assert!(lost_data.eq(actual.iter().map(|(index, _)| *index)), "{context}");
            for (index, bytes) in actual {
                assert_eq!(Some(&bytes), expected[index].as_ref(), "{context}");
                original[index].resize(shard_len, 0);
                assert_eq!(bytes, original[index], "{context}");
            }
        }
        Err(()) => assert!(
            matches!(
                actual,
                Err(NvstDropReason::Unsupported(
                    NvstUnsupportedFeature::FecRepair
                ))
            ),
            "{context}"
        ),
    }
}

#[test]
fn partial_sums_multiply_like_the_field_for_every_pair() {
    let every_byte = (0..=u8::MAX).collect::<Vec<_>>();
    let mut bit_sums = std::array::from_fn(|_| Vec::new());
    for coefficient in 0..=u8::MAX {
        let mut product = vec![0xaa; 256];
        let terms = [(coefficient, every_byte.as_slice())];
        gf256_sum_products(&mut product, &mut bit_sums, terms.into_iter());
        for (value, product) in every_byte.iter().zip(product) {
            assert_eq!(product, gf256_multiply(coefficient, *value));
        }
    }
}

#[test]
fn reconstruction_matches_the_bytewise_reference() {
    let mut random = fastrand::Rng::with_seed(0x11d);
    for case in 0..600 {
        let data_shards = random.usize(1..=40);
        let parity_shards = random.usize(1..=16);
        let shard_len = match case % 4 {
            0 => random.usize(0..=17),
            1 => random.usize(0..=8) * 16,
            _ => random.usize(1..=200),
        };
        let mut order = (0..data_shards + parity_shards).collect::<Vec<_>>();
        random.shuffle(&mut order);
        // From nothing lost, through exactly the recoverable limit, to beyond it.
        let lost = match case % 3 {
            0 => parity_shards,
            1 => random.usize(0..=parity_shards),
            _ => random.usize(0..=(parity_shards + 3).min(order.len())),
        };
        check_block(&mut random, data_shards, parity_shards, shard_len, &order[..lost]);
    }
}

#[test]
fn reconstruction_matches_the_reference_for_stream_sized_blocks() {
    let mut random = fastrand::Rng::with_seed(7);
    for (data_shards, parity_shards, shard_len) in [(104, 21, 1_296), (104, 37, 1_297)] {
        let burst = (40..40 + parity_shards).collect::<Vec<_>>();
        check_block(&mut random, data_shards, parity_shards, shard_len, &burst);
        check_block(&mut random, data_shards, parity_shards, shard_len, &burst[1..]);
        let too_many = (40..=40 + parity_shards).collect::<Vec<_>>();
        check_block(&mut random, data_shards, parity_shards, shard_len, &too_many);
    }
    // The field has room for 255 shards; one more is refused.
    check_block(&mut random, 212, 43, 33, &(0..43).collect::<Vec<_>>());
    check_block(&mut random, 213, 43, 33, &[5]);
}

/// The scanner this crate shipped before it used `memmem`.
fn reference_start_code(bytes: &[u8]) -> Option<(usize, usize)> {
    for (offset, prefix) in bytes.windows(3).enumerate() {
        if prefix == [0, 0, 1] {
            return Some((offset, 3));
        }
        if prefix == [0, 0, 0] && bytes.get(offset + 3) == Some(&1) {
            return Some((offset, 4));
        }
    }
    None
}

#[test]
fn start_codes_are_found_at_every_alignment_and_buffer_end() {
    for len in 0..100 {
        assert_eq!(find_annex_b_start_code(&vec![0xff; len]), None);
        assert_eq!(find_annex_b_start_code(&vec![0; len]), None);
        for offset in 0..len {
            for code in [&[0, 0, 1][..], &[0, 0, 0, 1]] {
                let mut bytes = vec![0xff; len];
                // A code that does not fit is cut off by the end of the buffer.
                let written = code.len().min(len - offset);
                bytes[offset..offset + written].copy_from_slice(&code[..written]);
                let expected = (written == code.len()).then_some((offset, code.len()));
                assert_eq!(find_annex_b_start_code(&bytes), expected);
            }
        }
    }
}

#[test]
fn start_code_scan_matches_the_bytewise_reference() {
    let mut random = fastrand::Rng::with_seed(1);
    for _ in 0..20_000 {
        let len = random.usize(0..80);
        // Mostly zeros and ones, so runs, overlaps and near misses are common.
        let bytes = (0..len).map(|_| random.u8(..3)).collect::<Vec<_>>();
        assert_eq!(find_annex_b_start_code(&bytes), reference_start_code(&bytes));
    }
}
