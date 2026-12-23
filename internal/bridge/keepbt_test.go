package bridge

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func testBridge(t *testing.T, state string) *Bridge {
	t.Helper()
	dir := t.TempDir()
	p := Paths{Conf: filepath.Join(dir, "conf"), State: filepath.Join(dir, "state.json")}
	if err := os.WriteFile(p.Conf, []byte("JVC_MAC=\"00:11:22:33:44:55\"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if state != "" {
		if err := os.WriteFile(p.State, []byte(state), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	b, err := New(p, nil)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestStateFile(t *testing.T) {
	for _, c := range []struct {
		state      string
		link, keep bool
	}{{"", true, false}, {`{"link": false}`, false, false}, {`{"link": true, "keep_bt": true}`, true, true}, {"junk", true, false}} {
		b := testBridge(t, c.state)
		if b.linkEnabled.Load() != c.link || b.keepBT.Load() != c.keep {
			t.Errorf("%q → link %v, keep %v", c.state, b.linkEnabled.Load(), b.keepBT.Load())
		}
		b.saveState()
		b.loadState()
		if b.linkEnabled.Load() != c.link || b.keepBT.Load() != c.keep {
			t.Errorf("%q not saved and read back", c.state)
		}
	}
}

func TestKeepBT(t *testing.T) {
	b := testBridge(t, "")
	see := func(source string) time.Duration {
		b.source = source
		b.sourceChanged()
		if b.keepAt.IsZero() {
			return 0
		}
		return time.Until(b.keepAt).Round(time.Second)
	}
	if see("FM") != 0 {
		t.Error("switch off: FM must be left alone")
	}
	b.keepBT.Store(true)
	if d := see("FM"); d != time.Second {
		t.Errorf("FM: waits %v", d)
	}
	if see(btAudio) != 0 || see("00 00") != 0 {
		t.Error("BT audio and sources we don't know must be left alone")
	}
	// The radio keeps falling back to FM: longer and longer waits, up to a minute.
	b.keepTries = 3
	see(btAudio)
	if d := see("FM"); d != 8*time.Second {
		t.Errorf("4th try waits %v", d)
	}
	b.keepTries, b.keepAt = 500, time.Time{}
	if d := see("FM"); d != keepBTMaxWait {
		t.Errorf("many tries: waits %v", d)
	}
	// It stayed on BT audio for a while: a new change is answered at once again.
	see(btAudio)
	b.btSince = time.Now().Add(-2 * keepBTMaxWait)
	if d := see("AUX"); d != time.Second {
		t.Errorf("after a stay: waits %v", d)
	}
}
