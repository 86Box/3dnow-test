NASM      ?= nasm
PYTHON    ?= python3
QEMU      ?= qemu-system-i386

IMG       := 3dnow_test.img
BOOT_BIN  := boot.bin
STAGE2_BIN := test3dnow.bin

.PHONY: all clean run-qemu run-qemu-k6 run-qemu-no3dnow

all: $(IMG)

$(STAGE2_BIN): test3dnow.asm
	$(NASM) -f bin -o $@ $<

$(BOOT_BIN): boot.asm $(STAGE2_BIN)
	@SECTORS=$$($(PYTHON) -c "import os, math; print(max(1, math.ceil(os.path.getsize('$(STAGE2_BIN)') / 512)))"); \
	echo "Stage 2 size: $$(wc -c < $(STAGE2_BIN)) bytes ($$SECTORS sectors)"; \
	$(NASM) -f bin -DSTAGE2_SECTORS=$$SECTORS -o $@ $<

$(IMG): $(BOOT_BIN) $(STAGE2_BIN)
	$(PYTHON) -c "import sys; \
		boot = open('$(BOOT_BIN)', 'rb').read(); \
		st2  = open('$(STAGE2_BIN)', 'rb').read(); \
		assert len(boot) == 512, f'boot sector must be 512 bytes, got {len(boot)}'; \
		assert len(st2) <= 63 * 512, f'stage2 exceeds reserved area: {len(st2)}'; \
		img = bytearray(1474560); \
		img[0:512] = boot; \
		img[512:512+len(st2)] = st2; \
		img[64*512:64*512+3] = b'\xf0\xff\xff'; \
		img[73*512:73*512+3] = b'\xf0\xff\xff'; \
		img[82*512:82*512+12] = b'3DNOW TEST \x08'; \
		open('$(IMG)', 'wb').write(img); \
		print('Created $(IMG) (1,474,560 bytes / 1.44MB)')"

run-qemu: $(IMG)
	$(QEMU) -cpu athlon -fda $(IMG) -boot a -nographic -serial mon:stdio

run-qemu-k6: $(IMG)
	$(QEMU) -cpu qemu32,+mmx,+3dnow,-3dnowext -fda $(IMG) -boot a -nographic -serial mon:stdio

run-qemu-no3dnow: $(IMG)
	$(QEMU) -cpu qemu32,-3dnow,-3dnowext -fda $(IMG) -boot a -nographic -serial mon:stdio

clean:
	rm -f $(BOOT_BIN) $(STAGE2_BIN) $(IMG)
