"""Tests for tools/manifest_log.py: honest path plus every tamper the verifier claims to catch."""
import json, sys
from pathlib import Path
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import manifest_log as ml


@pytest.fixture
def env(tmp_path):
    priv, pub, log = tmp_path / "k" / "sk", tmp_path / "pub", tmp_path / "log"
    assert ml.keygen(priv, pub) == 0
    mans = []
    for i in range(5):
        m = tmp_path / f"manifest-{i}.txt"
        m.write_text(f"{i:064x}  app/file{i}.php\n")
        assert ml.seal(m, log, priv) == 0
        mans.append(m)
    return priv, pub, log, mans


def test_every_sealed_manifest_verifies(env):
    _, pub, log, mans = env
    for m in mans:
        ok, why = ml.verify(m, log, pub)
        assert ok, why


def test_resealing_is_a_no_op(env):
    priv, pub, log, mans = env
    assert ml.seal(mans[0], log, priv) == 0
    assert len((log / ml.ENTRIES).read_text().splitlines()) == 5


def test_changed_backup_is_rejected(env):
    _, pub, log, mans = env
    mans[2].write_text(mans[2].read_text() + "deadbeef  app/backdoor.php\n")
    ok, why = ml.verify(mans[2], log, pub)
    assert not ok and "matches no sealed manifest" in why


def test_wrong_public_key_is_rejected(env, tmp_path):
    _, _, log, mans = env
    ml.keygen(tmp_path / "other-sk", tmp_path / "other-pub")
    ok, why = ml.verify(mans[0], log, tmp_path / "other-pub")
    assert not ok and "bad signature" in why


def test_edited_old_entry_is_rejected(env):
    _, pub, log, mans = env
    lines = (log / ml.ENTRIES).read_text().splitlines()
    lines[1] = "0" * 64 + "  manifest-1.txt"
    (log / ml.ENTRIES).write_text("\n".join(lines) + "\n")
    ok, why = ml.verify(mans[4], log, pub)
    assert not ok and "does not match the log entries" in why


def test_unsigned_appended_entry_is_rejected(env, tmp_path):
    _, pub, log, _ = env
    forged = tmp_path / "forged.txt"; forged.write_text("evil\n")
    with open(log / ml.ENTRIES, "a") as f:
        f.write(f"{ml._sha_file(forged)}  forged.txt\n")
    ok, why = ml.verify(forged, log, pub)
    assert not ok and "not covered by any signature" in why


def test_rolled_back_log_is_detected_by_size_order(env):
    _, pub, log, mans = env
    heads = (log / ml.HEADS).read_text().splitlines()
    (log / ml.HEADS).write_text("\n".join(heads + [heads[1]]) + "\n")   # replay an old, genuinely signed head
    ok, why = ml.verify(mans[0], log, pub)
    assert not ok and "does not extend" in why


def test_tampered_signature_is_rejected(env):
    _, pub, log, mans = env
    heads = [json.loads(l) for l in (log / ml.HEADS).read_text().splitlines()]
    heads[3]["root"] = "00" * 32
    (log / ml.HEADS).write_text("\n".join(json.dumps(h) for h in heads) + "\n")
    ok, why = ml.verify(mans[0], log, pub)
    assert not ok and "bad signature" in why


def test_empty_log_is_rejected(tmp_path):
    ml.keygen(tmp_path / "sk", tmp_path / "pub")
    m = tmp_path / "m.txt"; m.write_text("x\n")
    ok, why = ml.verify(m, tmp_path / "nolog", tmp_path / "pub")
    assert not ok and "no signed tree heads" in why


def test_keygen_refuses_to_overwrite(tmp_path):
    assert ml.keygen(tmp_path / "sk", tmp_path / "pub") == 0
    assert ml.keygen(tmp_path / "sk", tmp_path / "pub2") == 1


def test_real_drill_manifest_round_trip(tmp_path):
    real = Path("/mnt/user-data/uploads/Downloads/Claude Downloads/Portfolio Showcases/Phase 4 - Security/"
                "Recovery Drills/phoenix/results/manifest-expected-20261127T233710Z.txt")
    if not real.exists():
        pytest.skip("real manifest not staged")
    ml.keygen(tmp_path / "sk", tmp_path / "pub")
    m = tmp_path / real.name; m.write_bytes(real.read_bytes())
    ml.seal(m, tmp_path / "log", tmp_path / "sk")
    assert ml.verify(m, tmp_path / "log", tmp_path / "pub")[0]


def test_check_log_cli(env, capsys):
    _, pub, log, _ = env
    assert ml.main(["check-log", "--log", str(log), "--pub", str(pub)]) == 0
    assert "5 signed tree heads, 5 entries" in capsys.readouterr().out
