# Ballblazer (Atari 5200) -- FujiNet two-player netplay.
#
#   make                 the netplay image (build/bb_net.a52), SRV_HOST/SRV_PORT
#   make verify-org      the 128K Super Cart wrapping alone plays as the 32K
#   make reloc           the moved engine's source is the original, byte for
#                        byte, and every relocated byte is accounted for
#   make reloc-equiv     the moved engine against the original, call by call
#   make hook            local-only build + patch audit + cart rules
#   make det             determinism A/B: fuzz inputs; B adds dropped frames
#                        and jitter; every tick's whole-state checksum must
#                        match; det-neg (the facing fix left out) must fail
#   make run-hook        the local-only build in a MAME window: must play as stock
#   make profile         M0: the stock game's RAM and cart map (build/prof.txt)
#   make lag             the interception proof: START answered d ticks late
#   make lobby           the relay's FujiNet Lobby registration, against a mock
#   make rig             2 x fujinet-pc + relay + 2 x MAME, 300 s, cart guard
#   make m4              desync injection -> detect -> push -> recover
#   make peerleft        the opponent walks out, both notice-screen branches
#   make fullgame        a 1-minute game to GAME OVER, both BIOSes, cart lag
#   make play            two playable consoles side by side on this machine
#   make shots           README screenshots
#   make ladder          every gate, in order
#   make relay           the C relay (server/c)

SRV_HOST    ?= fujinet.online
SRV_PORT    ?= 9802
GAME_APPKEY ?= 43
RIG_PORT    ?= 9898
BUILD       := build
CA65        ?= ca65
LD65        ?= ld65
PY          ?= python3
ROM32       := $(BUILD)/bb32.bin

SRCS := src/main.s src/bank.s src/boot.s src/defs.inc src/vars.inc src/bb.cfg \
        src/ui/text.s src/netcode/mailbox.s src/netcode/session.s src/netcode/pump.s \
        src/netcode/lockstep.s src/netcode/resync.s src/netcode/image.inc \
        src/gen/simcells.inc \
        tools/patches.py tools/build_rom.py tools/check_patch.py tools/checkrom.py

.PHONY: all verify-org reloc reloc-equiv hook run-hook profile relay clean FORCE det lag \
        rig lobby m4 peerleft fullgame play ladder shots wan
all: $(BUILD)/bb_net.a52

$(BUILD):
	mkdir -p $@

# The original, found in rom/ by its SHA-1 (any file name).
$(ROM32): tools/romfile.py | $(BUILD)
	$(PY) tools/romfile.py $@

# The moved engine, generated from the ROM (never committed).
$(BUILD)/engine.s: $(ROM32) tools/relocate.py tools/dis/engine.info
	$(PY) tools/relocate.py $(ROM32) $@
$(BUILD)/engine_stock.s: $(ROM32) tools/relocate.py tools/dis/engine.info
	$(PY) tools/relocate.py $(ROM32) $@ --stock
$(BUILD)/engine.o: $(BUILD)/engine.s
	$(CA65) -g -o $@ $<

# The server endpoint is baked in; regenerate only when it changes.
$(BUILD)/srv_endpoint.inc: FORCE | $(BUILD)
	@printf 'SRV_SPEC:       .byte "N:TCP://%s:%s/", 0\n' "$(SRV_HOST)" "$(SRV_PORT)" > $@.tmp
	@cmp -s $@.tmp $@ || mv $@.tmp $@
	@rm -f $@.tmp
$(BUILD)/rig_endpoint.inc: FORCE | $(BUILD)
	@printf 'SRV_SPEC:       .byte "N:TCP://127.0.0.1:%s/", 0\n' "$(RIG_PORT)" > $@.tmp
	@cmp -s $@.tmp $@ || mv $@.tmp $@
	@rm -f $@.tmp
$(BUILD)/rig_dead_endpoint.inc: | $(BUILD)
	@printf 'SRV_SPEC:       .byte "N:TCP://127.0.0.1:9/", 0\n' > $@
FORCE:

# build/<name>.a52 from the netcode assembled with that variant's flags
# $(call variant,name,endpoint,flags,patch-skip)
define variant
$(BUILD)/$(1).flags: FORCE | $(BUILD)
	@echo '$(2) $(3) $(4)' > $$@.tmp
	@cmp -s $$@.tmp $$@ || mv $$@.tmp $$@
	@rm -f $$@.tmp
$(BUILD)/$(1).net: $(SRCS) $(BUILD)/$(1).flags $(BUILD)/engine.o $(BUILD)/srv_endpoint.inc $(BUILD)/rig_endpoint.inc $(BUILD)/rig_dead_endpoint.inc
	@mkdir -p $(BUILD)/$(1).d
	@cp $(2) $(BUILD)/$(1).d/srv_endpoint.inc
	$(CA65) -g -I src -I $(BUILD)/$(1).d -D GAME_APPKEY=$(GAME_APPKEY) $(3) -o $(BUILD)/$(1).o src/main.s
	$(LD65) -C src/bb.cfg -o $$@ -Ln $(BUILD)/$(1).lbl -m $(BUILD)/$(1).map $(BUILD)/$(1).o $(BUILD)/engine.o
$(BUILD)/$(1).a52: $(BUILD)/$(1).net $(ROM32)
	PATCH_SKIP=$(4) $(PY) tools/build_rom.py $(ROM32) $$< $(BUILD)/$(1).lbl $(BUILD)/$(1).map $$@
	$(PY) tools/check_patch.py $(ROM32) $$@
	$(PY) tools/checkrom.py $$@ $(BUILD)/$(1).map $(BUILD)/$(1).lbl
endef

EP  := $(BUILD)/srv_endpoint.inc
REP := $(BUILD)/rig_endpoint.inc
DEP := $(BUILD)/rig_dead_endpoint.inc
$(eval $(call variant,bb_net,$(EP),-D BUILD_KIND=1))
$(eval $(call variant,bb_hook,$(EP),-D BUILD_KIND=0))
$(eval $(call variant,bb_rig1,$(DEP),-D BUILD_KIND=1 -D FUZZ=1 -D GUEST_SEED=17))
$(eval $(call variant,bb_rig2,$(REP),-D BUILD_KIND=1 -D FUZZ=1 -D AUTO_JOIN=1 -D GUEST_SEED=34))
$(eval $(call variant,bb_play,$(REP),-D BUILD_KIND=1))
$(eval $(call variant,bb_full1,$(DEP),-D BUILD_KIND=1 -D FUZZ=1 -D QUICKGAME=1 -D GUEST_SEED=17))
$(eval $(call variant,bb_full2,$(REP),-D BUILD_KIND=1 -D FUZZ=1 -D QUICKGAME=1 -D AUTO_JOIN=1 -D GUEST_SEED=34))
$(eval $(call variant,bb_trig1,$(DEP),-D BUILD_KIND=1 -D FUZZ=1 -D TRACE=1 -D GUEST_SEED=17))
$(eval $(call variant,bb_trig2,$(REP),-D BUILD_KIND=1 -D FUZZ=1 -D TRACE=1 -D AUTO_JOIN=1 -D GUEST_SEED=34))
$(eval $(call variant,bb_lag0,$(EP),-D BUILD_KIND=2 -D SOLO_DELAY=0))
$(eval $(call variant,bb_lag,$(EP),-D BUILD_KIND=2 -D SOLO_DELAY=14))
$(eval $(call variant,bb_detA,$(EP),-D BUILD_KIND=2 -D FUZZ=1 -D TRACE=1))
$(eval $(call variant,bb_detB,$(EP),-D BUILD_KIND=2 -D FUZZ=1 -D TRACE=1 -D STALL_N=9 -D JITTER=1))
# det-neg: the logic steers by the DLIs' facing again (the fix left out)
NEG_SKIP := 5489,5594,96BA,96D4,9D45,9D5D,9DB7,9DCF,9DDD,9DDF,9E2E,9E30,9288,94CF
$(eval $(call variant,bb_detN,$(EP),-D BUILD_KIND=2 -D FUZZ=1 -D TRACE=1 -D STALL_N=9 -D JITTER=1,$(NEG_SKIP)))

verify-org: $(ROM32)
	$(PY) tools/build_rom.py --org $(ROM32) $(BUILD)/org128.a52
	$(PY) tools/build_rom.py --split $(BUILD)/org128.a52 $(BUILD)/org32.bin
	cmp $(ROM32) $(BUILD)/org32.bin && echo "verify-org: split OK"

reloc: $(BUILD)/engine_stock.s
	$(PY) tools/relocdiff.py $(ROM32) $< $(BUILD)

# the moved engine against the original, call by call: record a fuzzed run
# of the det build, replay every recorded call on the original code
reloc-equiv: $(BUILD)/bb_detA.a52
	ENGREC_LBL=$(abspath $(BUILD)/bb_detA.lbl) ENGREC_MAP=$(abspath $(BUILD)/bb_detA.map) \
	    ENGREC_OUT=$(abspath $(BUILD)/engrec.bin) ENGREC_EVERY=4 END=14000 SECS=900 \
	    emu/run.sh $(BUILD)/bb_detA.a52 engrec
	$(PY) tools/engine_equiv.py $(ROM32) $(BUILD)/engrec.bin $(BUILD)/bb_detA.lbl

hook: $(BUILD)/bb_hook.a52

lag: $(BUILD)/bb_lag0.a52 $(BUILD)/bb_lag.a52
	test/run_lag.sh

det: $(BUILD)/bb_detA.a52 $(BUILD)/bb_detB.a52 $(BUILD)/bb_detN.a52
	test/run_det.sh
	DET_B=detN DET_EXPECT=fail test/run_det.sh

run-hook: $(BUILD)/bb_hook.a52
	emu/run.sh $<

profile: $(ROM32)
	cp $(ROM32) $(BUILD)/bb32.a52
	PROF_ROM=$(abspath $(ROM32)) PROF_SECS=900 SECS=2400 emu/run.sh $(BUILD)/bb32.a52 profile > $(BUILD)/prof.txt
	$(PY) tools/m0_report.py $(BUILD)/prof.txt

relay:
	$(MAKE) -C server/c

# every gate, in order
ladder: verify-org reloc reloc-equiv hook lag det lobby rig m4 peerleft fullgame

# the README's screenshots (docs/screenshots from build/rigshot)
shots: $(BUILD)/bb_rig1.a52 $(BUILD)/bb_rig2.a52 relay
	RIG=$(abspath $(BUILD)/rigshot) RIG_MODE=peerleft LEAVE_MODE=clean RIG_SECS=150 LEAVE_SECS=100 \
	    SHOT_SES=1 SHOT_TICKS=900,2000,4000 RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) test/run_rig.sh
	mkdir -p docs/screenshots
	cp $(BUILD)/rigshot/snap1/session3.png docs/screenshots/lobby.png
	cp $(BUILD)/rigshot/snap2/session4.png docs/screenshots/matched.png
	cp $(BUILD)/rigshot/snap1/shot02000.png docs/screenshots/host-tick2000.png
	cp $(BUILD)/rigshot/snap2/shot02000.png docs/screenshots/guest-tick2000.png
	cp $(BUILD)/rigshot/snap1/a5200/0000.png docs/screenshots/opponent-left.png

# two playable consoles side by side on this machine (MAME windows)
play: $(BUILD)/bb_play.a52 relay
	RIG_PORT=$(RIG_PORT) tools/play_local.sh

lobby: relay
	$(PY) tools/test_lobby_pub.py

rig: $(BUILD)/bb_rig1.a52 $(BUILD)/bb_rig2.a52 relay
	RIG_GUARD=1 RIG_SECS=300 RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) test/run_rig.sh

m4: $(BUILD)/bb_rig1.a52 $(BUILD)/bb_rig2.a52 relay
	RIG_SECS=150 RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) RIG_MODE=m4 test/run_rig.sh

# a fuzzed 1-minute game to GAME OVER over the relay, on both BIOSes, with
# the cart guard and the slow-switch model
fullgame: $(BUILD)/bb_full1.a52 $(BUILD)/bb_full2.a52 relay
	RIG=$(BUILD)/rigfull IMG1=$(abspath $(BUILD)/bb_full1.a52) IMG2=$(abspath $(BUILD)/bb_full2.a52) \
	    RIG_SECS=240 RIG_MODE=full RIG_GUARD=1 CARTLAG=2 SYSTEM=a5200 \
	    RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) test/run_rig.sh
	RIG=$(BUILD)/rigfulla IMG1=$(abspath $(BUILD)/bb_full1.a52) IMG2=$(abspath $(BUILD)/bb_full2.a52) \
	    RIG_SECS=240 RIG_MODE=full RIG_GUARD=1 CARTLAG=2 SYSTEM=a5200a \
	    RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) test/run_rig.sh

# the rig over an internet-like path to the relay (netem: about the user's
# 42-50 ms round trip, with jitter): both consoles must hold 60 ticks/s
# (WAN_MIN_RATE after the first 20 s) with at most WAN_MAX_DROP dropped
# frames a minute. WAN_DELAY is the input delay the relay hands out;
# FNPC_DIST picks the fujinet-pc build (with or without TCP_NODELAY).
# Needs sch_netem loaded (sudo modprobe sch_netem).
WAN_NETEM    ?= delay 25ms 4ms distribution normal
WAN_DELAY    ?= 10
WAN_MIN_RATE ?= 59.5
WAN_MAX_DROP ?= 1
WAN_RIG      ?= $(BUILD)/rigwan
WAN_IMG      ?= bb_rig
wan: $(BUILD)/$(WAN_IMG)1.a52 $(BUILD)/$(WAN_IMG)2.a52 relay
	RIG=$(abspath $(WAN_RIG)) RIG_MODE=rate RIG_SECS=180 RIG_NETEM="$(WAN_NETEM)" \
	    IMG1=$(abspath $(BUILD)/$(WAN_IMG)1.a52) IMG2=$(abspath $(BUILD)/$(WAN_IMG)2.a52) \
	    DELAY=$(WAN_DELAY) WAN_MIN_RATE=$(WAN_MIN_RATE) WAN_MAX_DROP=$(WAN_MAX_DROP) \
	    RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) test/run_rig.sh

peerleft: $(BUILD)/bb_rig1.a52 $(BUILD)/bb_rig2.a52 relay
	RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) RIG_MODE=peerleft LEAVE_MODE=clean test/run_rig.sh
	RIG_PORT=$(RIG_PORT) GAME_APPKEY=$(GAME_APPKEY) RIG_MODE=peerleft LEAVE_MODE=timeout test/run_rig.sh

clean:
	rm -rf $(BUILD)
