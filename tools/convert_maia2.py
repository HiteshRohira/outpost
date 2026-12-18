#!/usr/bin/env python3
"""Convert the official Maia-2 PyTorch chess model to an Apple CoreML FP16 .mlpackage.

Downloads (and caches) the official Maia-2 checkpoint via the `maia2` package,
strips the training-only auxiliary `fc_2` (side_info) head, exports the inference
graph with `torch.export`, converts it to a CoreML MLProgram targeting iOS 17+ in FP16 precision,
exports the 1880-move UCI vocabulary and Elo bucket metadata, and verifies
numerical parity + latency against the original PyTorch model.

Usage:
    /tmp/maia2-venv/bin/python tools/convert_maia2.py
    /tmp/maia2-venv/bin/python tools/convert_maia2.py --model-type rapid --benchmark-runs 50
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import statistics
import time
from pathlib import Path

import chess
import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
from maia2 import inference as maia2_inference
from maia2 import model as maia2_model
from maia2 import utils as maia2_utils

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUTPUT_DIR = REPO_ROOT / "Outpost" / "Resources" / "maia"
DEFAULT_CACHE_DIR = Path.home() / ".cache" / "maia2"

# Plane order exactly as maia2.utils.board_to_tensor, applied to the board AFTER
# `chess.Board.mirror()` when Black is to move. "mover" = side to move (always shown as
# White on the tensor); "enemy" = the other side. Tensor index is [channel, rank_index,
# file_index] with rank_index 0 = rank 1 (python-chess square // 8) and file_index 0 = file a.
PLANE_NAMES = [
    "mover_pawn",
    "mover_knight",
    "mover_bishop",
    "mover_rook",
    "mover_queen",
    "mover_king",
    "enemy_pawn",
    "enemy_knight",
    "enemy_bishop",
    "enemy_rook",
    "enemy_queen",
    "enemy_king",
    "turn_is_white_constant_1",
    "mover_kingside_castle",
    "mover_queenside_castle",
    "enemy_kingside_castle",
    "enemy_queenside_castle",
    "en_passant_target",
]

VERIFICATION_POSITIONS = [
    {
        "name": "starting_position_white_1500",
        "description": "Standard starting position (White to move, 1500 Elo)",
        "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "elo_self": 1500,
        "elo_oppo": 1500,
    },
    {
        "name": "sicilian_midgame_black_1600",
        "description": "Sicilian Najdorf middlegame (Black to move, tests board+move mirroring)",
        "fen": "r1bqkb1r/1p2pppp/p1np1n2/8/3NP3/2N1B3/PPP2PPP/R2QKB1R b KQkq - 1 6",
        "elo_self": 1600,
        "elo_oppo": 1600,
    },
    {
        "name": "castling_asymmetric_black_1400",
        "description": "Asymmetric castling rights (White castled, Black has kq only, Black to move)",
        "fen": "r3k2r/pppq1ppp/2npbn2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQ1RK1 b kq - 2 7",
        "elo_self": 1400,
        "elo_oppo": 1400,
    },
    {
        "name": "castling_rights_italian_white_1400",
        "description": "Italian Game with castling available (White to move, KQkq)",
        "fen": "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4",
        "elo_self": 1400,
        "elo_oppo": 1400,
    },
    {
        "name": "en_passant_white_1700",
        "description": "Position with legal en passant capture (White to move, d5xe6)",
        "fen": "rnbqkbnr/ppp2ppp/8/3Pp3/8/8/PPP1PPPP/RNBQKBNR w KQkq e6 0 3",
        "elo_self": 1700,
        "elo_oppo": 1700,
    },
    {
        "name": "en_passant_black_1500",
        "description": "Position with legal en passant capture (Black to move, d4xe3, mirrored ep)",
        "fen": "rnbqkbnr/ppp1pppp/8/8/3pP3/5N2/PPPP1PPP/RNBQKB1R b KQkq e3 0 3",
        "elo_self": 1500,
        "elo_oppo": 1500,
    },
    {
        "name": "promotion_white_1800",
        "description": "Endgame pawn promotion position (White pawn on e7, White to move)",
        "fen": "8/4P1kp/6p1/8/8/6P1/5P1P/6K1 w - - 0 40",
        "elo_self": 1800,
        "elo_oppo": 1800,
    },
    {
        "name": "promotion_black_1200",
        "description": "Endgame pawn promotion position (Black pawn on b2, Black to move, mirrored promotion)",
        "fen": "6k1/5ppp/8/8/8/1K6/1p6/R7 b - - 0 45",
        "elo_self": 1200,
        "elo_oppo": 1200,
    },
    {
        "name": "elo_sensitivity_low_1100",
        "description": "Middlegame tactical position at low Elo (1100 vs 1100)",
        "fen": "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/3P1N2/PPP2PPP/RNBQK2R b KQkq - 0 4",
        "elo_self": 1100,
        "elo_oppo": 1100,
    },
    {
        "name": "elo_sensitivity_high_2000",
        "description": "Same middlegame tactical position at high Elo (2000 vs 2000)",
        "fen": "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/3P1N2/PPP2PPP/RNBQK2R b KQkq - 0 4",
        "elo_self": 2000,
        "elo_oppo": 2000,
    },
]


class Maia2InferenceWrapper(nn.Module):
    """Inference-only wrapper around MAIA2Model.

    Reproduces MAIA2Model.forward() identically for policy and value heads while
    omitting the unused training-only `fc_2` (side_info) linear projection (~2.07M
    parameters / ~4.1 MB in FP16).
    """

    def __init__(self, base_model: nn.Module):
        super().__init__()
        self.cfg = base_model.cfg
        self.chess_cnn = base_model.chess_cnn
        self.to_patch_embedding = base_model.to_patch_embedding
        self.pos_embedding = base_model.pos_embedding
        self.elo_embedding = base_model.elo_embedding
        self.transformer = base_model.transformer
        self.last_ln = base_model.last_ln
        self.fc_1 = base_model.fc_1
        self.fc_3_1 = base_model.fc_3_1
        self.fc_3 = base_model.fc_3

    def forward(
        self,
        board: torch.Tensor,
        elo_self: torch.Tensor,
        elo_oppo: torch.Tensor,
    ) -> tuple[torch.Tensor, torch.Tensor]:
        batch_size = board.size(0)
        x = board.view(batch_size, self.cfg.input_channels, 8, 8)
        embs = self.chess_cnn(x)
        embs = embs.view(batch_size, embs.size(1), 64)
        tokens = self.to_patch_embedding(embs)
        tokens = tokens + self.pos_embedding

        elo_emb_self = self.elo_embedding(elo_self)
        elo_emb_oppo = self.elo_embedding(elo_oppo)
        elo_emb = torch.cat((elo_emb_self, elo_emb_oppo), dim=1)

        hidden = self.transformer(tokens, elo_emb).mean(dim=1)
        hidden = self.last_ln(hidden)

        policy_logits = self.fc_1(hidden)
        value_logit = self.fc_3(torch.relu(self.fc_3_1(hidden))).squeeze(dim=-1)
        return policy_logits, value_logit


def build_elo_buckets() -> list[dict]:
    elo_dict = maia2_utils.create_elo_dict()
    buckets = []
    for label, idx in sorted(elo_dict.items(), key=lambda kv: kv[1]):
        if label.startswith("<"):
            min_elo = None
            max_elo = int(label[1:]) - 1
        elif label.startswith(">="):
            min_elo = int(label[2:])
            max_elo = None
        else:
            lo, hi = label.split("-")
            min_elo = int(lo)
            max_elo = int(hi)
        buckets.append(
            {
                "index": idx,
                "label": label,
                "min_elo": min_elo,
                "max_elo": max_elo,
            }
        )
    return buckets


def directory_size_bytes(path: Path) -> int:
    total = 0
    for entry in path.rglob("*"):
        if entry.is_file():
            total += entry.stat().st_size
    return total


def softmax_masked(logits: np.ndarray, legal_mask: np.ndarray) -> np.ndarray:
    masked = np.where(legal_mask.astype(bool), logits.astype(np.float64), -np.inf)
    max_val = np.max(masked)
    exp = np.exp(masked - max_val)
    return exp / np.sum(exp)


def convert_to_coreml(
    model_type: str,
    cache_dir: Path,
    output_dir: Path,
) -> tuple[nn.Module, ct.models.MLModel, Path]:
    output_dir.mkdir(parents=True, exist_ok=True)
    cache_dir.mkdir(parents=True, exist_ok=True)

    print(f"[1/4] Loading official Maia-2 '{model_type}' checkpoint (cache: {cache_dir})...")
    pytorch_model = maia2_model.from_pretrained(
        model_type, device="cpu", save_root=str(cache_dir)
    )
    pytorch_model.eval()

    wrapper = Maia2InferenceWrapper(pytorch_model)
    wrapper.eval()

    total_params = sum(p.numel() for p in wrapper.parameters())
    print(f"      Inference wrapper parameters: {total_params:,} ({total_params / 1e6:.2f}M)")

    print("[2/4] Exporting PyTorch inference graph (torch.export -> ATEN)...")
    example_board = torch.zeros((1, 18, 8, 8), dtype=torch.float32)
    example_elo_self = torch.tensor([5], dtype=torch.int32)
    example_elo_oppo = torch.tensor([5], dtype=torch.int32)

    with torch.no_grad():
        exported = torch.export.export(
            wrapper,
            (example_board, example_elo_self, example_elo_oppo),
        ).run_decompositions({})
        # Sanity check wrapper vs original model on export inputs
        orig_p, _, orig_v = pytorch_model(
            example_board, example_elo_self.long(), example_elo_oppo.long()
        )
        wrap_p, wrap_v = wrapper(example_board, example_elo_self, example_elo_oppo)
        assert torch.allclose(orig_p, wrap_p, atol=1e-6), "Wrapper policy mismatch!"
        assert torch.allclose(orig_v, wrap_v, atol=1e-6), "Wrapper value mismatch!"

    model_name = f"Maia2{model_type.capitalize()}.mlpackage"
    mlpackage_path = output_dir / model_name
    if mlpackage_path.exists():
        shutil.rmtree(mlpackage_path)

    print(f"[3/4] Converting to CoreML FP16 MLProgram (iOS 17+) -> {mlpackage_path}...")
    mlmodel = ct.convert(
        exported,
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
        inputs=[
            ct.TensorType(name="board", shape=(1, 18, 8, 8), dtype=np.float32),
            ct.TensorType(name="elo_self", shape=(1,), dtype=np.int32),
            ct.TensorType(name="elo_oppo", shape=(1,), dtype=np.int32),
        ],
        outputs=[
            ct.TensorType(name="policy_logits", dtype=np.float32),
            ct.TensorType(name="value_logit", dtype=np.float32),
        ],
    )

    asset_info = maia2_model._MODEL_ASSETS[model_type]
    mlmodel.short_description = (
        f"Maia-2 ({model_type}) human-like chess policy and value network (FP16, iOS 17+)."
    )
    mlmodel.author = "CSSLab / University of Toronto (converted for Outpost)"
    mlmodel.license = "MIT (official Maia-2 release)"
    mlmodel.version = "1.0"
    mlmodel.input_description["board"] = (
        "1x18x8x8 float32 board planes in mover-as-White perspective (chess.Board.mirror() when Black to move)."
    )
    mlmodel.input_description["elo_self"] = (
        "Active player Elo bucket index (int32, 0..10: <1100, 1100-1199, ..., 1900-1999, >=2000)."
    )
    mlmodel.input_description["elo_oppo"] = (
        "Opponent Elo bucket index (int32, 0..10)."
    )
    mlmodel.output_description["policy_logits"] = (
        "Raw unmasked policy logits for all 1880 UCI moves (active-player perspective)."
    )
    mlmodel.output_description["value_logit"] = (
        "Raw value head output; active-player win probability is clamp(value_logit / 2 + 0.5, 0, 1)."
    )

    mlmodel.save(str(mlpackage_path))
    # torch.export conversion leaves a debug-only sidecar that is not part of the package manifest.
    (mlpackage_path / "executorch_debug_handle_mapping.json").unlink(missing_ok=True)

    # Export move vocabulary and metadata JSON files
    print("[4/4] Exporting move vocabulary and metadata JSON...")
    all_moves = maia2_utils.get_all_possible_moves()
    moves_path = output_dir / "maia2_moves.json"
    with moves_path.open("w", encoding="utf-8") as f:
        json.dump(all_moves, f, separators=(",", ":"))

    elo_buckets = build_elo_buckets()
    meta = {
        "model_variant": model_type,
        "mlpackage": model_name,
        "source_checkpoint_filename": asset_info["filename"],
        "source_checkpoint_sha256": asset_info["sha256"],
        "inference_parameters": total_params,
        "compute_precision": "float16",
        "minimum_deployment_target": "iOS17",
        "num_moves": len(all_moves),
        "board_planes": PLANE_NAMES,
        "inputs": {
            "board": {"shape": [1, 18, 8, 8], "dtype": "float32"},
            "elo_self": {"shape": [1], "dtype": "int32"},
            "elo_oppo": {"shape": [1], "dtype": "int32"},
        },
        "outputs": {
            "policy_logits": {"shape": [1, len(all_moves)], "dtype": "float32"},
            "value_logit": {"shape": [1], "dtype": "float32"},
        },
        "elo_mapping": {
            "start": 1100,
            "end": 2000,
            "interval": 100,
            "num_buckets": len(elo_buckets),
            "buckets": elo_buckets,
        },
        "value_postprocessing": {
            "active_player_win_prob": "clamp(value_logit / 2.0 + 0.5, 0.0, 1.0)",
            "white_win_prob_when_black_to_move": "1.0 - active_player_win_prob",
        },
        "black_to_move_mirroring": {
            "board": "Flip vertically (rank r -> 7 - r, same file), swap White/Black pieces, swap White/Black castling rights (preserving kingside/queenside), flip en passant square vertically, and set active turn plane (channel 12) to 1.0.",
            "moves": "Mirror legal UCI moves vertically (rank digit d -> 9 - d, keeping files and promotion suffix) for masking, then mirror selected UCI move back vertically.",
        },
    }
    meta_path = output_dir / "maia2_meta.json"
    with meta_path.open("w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)
        f.write("\n")

    pkg_bytes = directory_size_bytes(mlpackage_path)
    print(f"      Saved {mlpackage_path} ({pkg_bytes / (1024 * 1024):.2f} MB / {pkg_bytes:,} bytes)")
    print(f"      Saved {moves_path} ({moves_path.stat().st_size:,} bytes, {len(all_moves)} moves)")
    print(f"      Saved {meta_path} ({meta_path.stat().st_size:,} bytes)")

    return pytorch_model, mlmodel, mlpackage_path


def verify_and_benchmark(
    pytorch_model: nn.Module,
    mlpackage_path: Path,
    benchmark_runs: int = 50,
    warmup_runs: int = 5,
) -> list[dict]:
    print("\n=== Parity Verification (PyTorch FP32 vs CoreML FP16) ===")
    prepared = maia2_inference.prepare()
    all_moves_dict, elo_dict, all_moves_dict_reversed = prepared

    mlmodel_all = ct.models.MLModel(
        str(mlpackage_path), compute_units=ct.ComputeUnit.ALL
    )

    results = []
    max_prob_diff_overall = 0.0
    max_win_diff_overall = 0.0
    all_top1_match = True
    all_top5_set_match = True

    for case in VERIFICATION_POSITIONS:
        fen = case["fen"]
        elo_self = case["elo_self"]
        elo_oppo = case["elo_oppo"]

        # 1. Official PyTorch inference_each (ground truth)
        pt_move_probs_official, pt_win_prob_official = maia2_inference.inference_each(
            pytorch_model, prepared, fen, elo_self, elo_oppo
        )

        # 2. Exact preprocessing tensors for raw logit comparison + CoreML prediction
        board_tensor, elo_self_cat, elo_oppo_cat, legal_mask = (
            maia2_inference.preprocessing(
                fen, elo_self, elo_oppo, elo_dict, all_moves_dict
            )
        )
        with torch.no_grad():
            pt_logits_t, _, pt_val_t = pytorch_model(
                board_tensor.unsqueeze(0),
                torch.tensor([elo_self_cat], dtype=torch.long),
                torch.tensor([elo_oppo_cat], dtype=torch.long),
            )
        pt_logits = pt_logits_t.squeeze(0).numpy()
        pt_val = float(pt_val_t.squeeze(0).item())

        coreml_out = mlmodel_all.predict(
            {
                "board": board_tensor.unsqueeze(0).numpy().astype(np.float32),
                "elo_self": np.array([elo_self_cat], dtype=np.int32),
                "elo_oppo": np.array([elo_oppo_cat], dtype=np.int32),
            }
        )
        cm_logits = np.asarray(coreml_out["policy_logits"], dtype=np.float32).reshape(-1)
        cm_val = float(np.asarray(coreml_out["value_logit"], dtype=np.float32).reshape(-1)[0])

        legal_np = legal_mask.numpy()
        pt_probs = softmax_masked(pt_logits, legal_np)
        cm_probs = softmax_masked(cm_logits, legal_np)

        black_to_move = fen.split(" ")[1] == "b"
        legal_indices = np.flatnonzero(legal_np).tolist()

        def rank_moves(probs_arr: np.ndarray) -> list[tuple[str, float]]:
            items = []
            for idx in legal_indices:
                uci = all_moves_dict_reversed[idx]
                if black_to_move:
                    uci = maia2_utils.mirror_move(uci)
                items.append((uci, float(probs_arr[idx])))
            items.sort(key=lambda x: x[1], reverse=True)
            return items

        pt_ranked = rank_moves(pt_probs)
        cm_ranked = rank_moves(cm_probs)

        pt_win_active = float(np.clip(pt_val / 2.0 + 0.5, 0.0, 1.0))
        cm_win_active = float(np.clip(cm_val / 2.0 + 0.5, 0.0, 1.0))
        pt_win_white = (1.0 - pt_win_active) if black_to_move else pt_win_active
        cm_win_white = (1.0 - cm_win_active) if black_to_move else cm_win_active

        # Sanity check our PyTorch path matches maia2.inference.inference_each
        assert abs(round(pt_win_white, 4) - pt_win_prob_official) <= 1e-4
        assert pt_ranked[0][0] == next(iter(pt_move_probs_official))

        logit_max_diff = float(np.max(np.abs(pt_logits - cm_logits)))
        prob_max_diff = float(np.max(np.abs(pt_probs - cm_probs)))
        prob_l1_diff = float(np.sum(np.abs(pt_probs - cm_probs)))
        win_diff = abs(pt_win_white - cm_win_white)

        top1_match = pt_ranked[0][0] == cm_ranked[0][0]
        pt_top5 = pt_ranked[:5]
        cm_top5 = cm_ranked[:5]
        top5_order_match = [m for m, _ in pt_top5] == [m for m, _ in cm_top5]
        top5_set_match = {m for m, _ in pt_top5} == {m for m, _ in cm_top5}

        max_prob_diff_overall = max(max_prob_diff_overall, prob_max_diff)
        max_win_diff_overall = max(max_win_diff_overall, win_diff)
        all_top1_match = all_top1_match and top1_match
        all_top5_set_match = all_top5_set_match and top5_set_match

        print(f"\n[{case['name']}] {case['description']}")
        print(f"  FEN: {fen} | Elo: {elo_self} vs {elo_oppo} (buckets {elo_self_cat}, {elo_oppo_cat})")
        print(
            f"  Max logit diff: {logit_max_diff:.5f} | Max prob diff: {prob_max_diff:.6f} | "
            f"L1 prob diff: {prob_l1_diff:.6f} | Win prob diff: {win_diff:.6f}"
        )
        print(
            f"  Win prob (White perspective): PyTorch={pt_win_white:.4f}, CoreML={cm_win_white:.4f} "
            f"(active raw value_logit: PT={pt_val:.4f}, CM={cm_val:.4f})"
        )
        print(
            f"  Top-1 match: {top1_match} | Top-5 order match: {top5_order_match} | Top-5 set match: {top5_set_match}"
        )
        print("  PyTorch Top-5:", ", ".join(f"{m}:{p:.4f}" for m, p in pt_top5))
        print("  CoreML  Top-5:", ", ".join(f"{m}:{p:.4f}" for m, p in cm_top5))

        results.append(
            {
                "name": case["name"],
                "fen": fen,
                "elo_self": elo_self,
                "elo_oppo": elo_oppo,
                "elo_self_bucket": elo_self_cat,
                "elo_oppo_bucket": elo_oppo_cat,
                "pt_top5": pt_top5,
                "cm_top5": cm_top5,
                "pt_win_white": pt_win_white,
                "cm_win_white": cm_win_white,
                "pt_value_logit": pt_val,
                "cm_value_logit": cm_val,
                "logit_max_diff": logit_max_diff,
                "prob_max_diff": prob_max_diff,
                "prob_l1_diff": prob_l1_diff,
                "win_diff": win_diff,
                "top1_match": top1_match,
                "top5_order_match": top5_order_match,
                "top5_set_match": top5_set_match,
            }
        )

    print("\n=== Parity Summary ===")
    print(f"  Positions verified: {len(results)}")
    print(f"  All Top-1 moves match: {all_top1_match}")
    print(f"  All Top-5 sets match:  {all_top5_set_match}")
    print(f"  Worst max probability diff: {max_prob_diff_overall:.6f}")
    print(f"  Worst win probability diff: {max_win_diff_overall:.6f}")

    # Fail loudly if FP16 drift exceeds reasonable bounds
    if max_prob_diff_overall > 0.01 or max_win_diff_overall > 0.01 or not all_top1_match:
        raise RuntimeError(
            f"Parity check exceeded tolerance: max_prob_diff={max_prob_diff_overall:.6f}, "
            f"max_win_diff={max_win_diff_overall:.6f}, all_top1_match={all_top1_match}"
        )

    # Benchmark inference latency across compute units
    print(f"\n=== CoreML Latency Benchmark ({warmup_runs} warmup + {benchmark_runs} timed runs) ===")
    sample_board, sample_elo_self, sample_elo_oppo, _ = maia2_inference.preprocessing(
        VERIFICATION_POSITIONS[0]["fen"], 1500, 1500, elo_dict, all_moves_dict
    )
    sample_inputs = {
        "board": sample_board.unsqueeze(0).numpy().astype(np.float32),
        "elo_self": np.array([sample_elo_self], dtype=np.int32),
        "elo_oppo": np.array([sample_elo_oppo], dtype=np.int32),
    }

    for cu_label, cu in [
        ("ALL (CPU+GPU+ANE)", ct.ComputeUnit.ALL),
        ("CPU_AND_NE", ct.ComputeUnit.CPU_AND_NE),
        ("CPU_ONLY", ct.ComputeUnit.CPU_ONLY),
    ]:
        m = ct.models.MLModel(str(mlpackage_path), compute_units=cu)
        for _ in range(warmup_runs):
            m.predict(sample_inputs)
        latencies_ms = []
        for _ in range(benchmark_runs):
            t0 = time.perf_counter()
            m.predict(sample_inputs)
            latencies_ms.append((time.perf_counter() - t0) * 1000.0)
        latencies_ms.sort()
        p50 = statistics.median(latencies_ms)
        p95 = latencies_ms[int(0.95 * (len(latencies_ms) - 1))]
        mean_ms = statistics.mean(latencies_ms)
        print(
            f"  {cu_label:18s}: mean={mean_ms:6.2f} ms | median={p50:6.2f} ms | "
            f"p95={p95:6.2f} ms | min={latencies_ms[0]:6.2f} ms"
        )

    return results


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Convert official Maia-2 PyTorch model to CoreML FP16 .mlpackage"
    )
    parser.add_argument(
        "--model-type",
        choices=["rapid", "blitz"],
        default="rapid",
        help="Maia-2 checkpoint variant to convert (default: rapid)",
    )
    parser.add_argument(
        "--cache-dir",
        type=Path,
        default=DEFAULT_CACHE_DIR,
        help="Directory to cache downloaded PyTorch weights (default: ~/.cache/maia2)",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=DEFAULT_OUTPUT_DIR,
        help="Output directory for .mlpackage and JSON files",
    )
    parser.add_argument(
        "--skip-verify",
        action="store_true",
        help="Skip parity verification and latency benchmarking",
    )
    parser.add_argument(
        "--benchmark-runs",
        type=int,
        default=50,
        help="Number of timed CoreML runs per compute unit (default: 50)",
    )
    args = parser.parse_args()

    pytorch_model, _, mlpackage_path = convert_to_coreml(
        model_type=args.model_type,
        cache_dir=args.cache_dir,
        output_dir=args.output_dir,
    )

    if not args.skip_verify:
        verify_and_benchmark(
            pytorch_model=pytorch_model,
            mlpackage_path=mlpackage_path,
            benchmark_runs=args.benchmark_runs,
        )


if __name__ == "__main__":
    main()
