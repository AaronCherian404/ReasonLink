#!/usr/bin/env python3
"""Instrument a copy of ESP's NVDLA kernel driver (opendla.ko) with per-task cycle
counters, to find where the ~79 ms per LeNet task goes on the board (2026-12-03).

Usage: nvdla_prof_patch.py <kmd/port/linux/nvdla_core_callbacks.c>   (edits in place;
run it on a copy, e.g. ~/m2/nvdla_prof/kmd). Build with VERBOSE=1 and VERBOSE=0 as
ESP does: make KDIR=... ARCH=riscv CROSS_COMPILE=riscv64-unknown-linux-gnu- VERBOSE=x

After every task the driver prints one line (dmesg):
  NVPROF tot=<cyc> exec=<cyc> wait=<cyc> proc=<cyc> isr=<cyc> nirq= nwake=
         nlog= log=<cyc> nreg= reg=<cyc> ndata= data=<cyc>
  tot   submit ioctl's task, entry to completion (78 MHz Ariane cycles)
  exec  dla_execute_task: initial programming of the first layers
  wait  sleeping in wait_for_completion (NVDLA running + interrupt latency)
  proc  dla_process_events after each wake-up (programs the next layers)
  isr   inside the interrupt handler;   log  inside dla_debug/dla_info (vprintk)
  reg   register reads/writes (ESP APB);  data  descriptor reads/writes (dma_buf)
"""
import sys

path = sys.argv[1]
src = open(path).read()

def sub(old, new, count=1):
    global src
    n = src.count(old)
    if n != count:
        sys.exit(f"patch: expected {count} match(es), found {n}: {old[:60]!r}")
    src = src.replace(old, new)

sub("#include <dla_engine.h>\n", """#include <dla_engine.h>

/* NVPROF: per-task cycle counters (reset at every submit) */
static inline u64 nvp_cyc(void) { u64 c; __asm__ __volatile__("rdcycle %0" : "=r"(c)); return c; }
static struct {
	u64 log, reg, data, isr, wait, proc;
	u32 nlog, nreg, ndata, nirq, nwake;
} nvp;
""")

# logging: time vprintk (VERBOSE=1); count calls in both builds
for fn, fmt in (("dla_debug", "pr_fmt(str)"), ("dla_info", "str")):
    sub(f"""void {fn}(const char *str, ...)
{{
#if (VERBOSE == 1)
	va_list args;
	va_start(args, str);
	vprintk({fmt}, args);
	va_end(args);
#endif
}}""", f"""void {fn}(const char *str, ...)
{{
	nvp.nlog++;
#if (VERBOSE == 1)
	{{
	va_list args;
	u64 t = nvp_cyc();

	va_start(args, str);
	vprintk({fmt}, args);
	va_end(args);
	nvp.log += nvp_cyc() - t;
	}}
#endif
}}""")

sub("""	writel(reg, nvdla_dev->base + addr);
}""", """	{
	u64 t = nvp_cyc();
	writel(reg, nvdla_dev->base + addr);
	nvp.reg += nvp_cyc() - t;
	nvp.nreg++;
	}
}""")
sub("""	return readl(nvdla_dev->base + addr);
}""", """	{
	u64 t = nvp_cyc();
	uint32_t v = readl(nvdla_dev->base + addr);
	nvp.reg += nvp_cyc() - t;
	nvp.nreg++;
	return v;
	}
}""")

sub("""	spin_lock_irqsave(&nvdla_dev->nvdla_lock, flags);
	dla_isr_handler(nvdla_dev->engine_context);""", """	{
	u64 t = nvp_cyc();

	spin_lock_irqsave(&nvdla_dev->nvdla_lock, flags);
	dla_isr_handler(nvdla_dev->engine_context);
	nvp.isr += nvp_cyc() - t;
	nvp.nirq++;
	}""")

# descriptor reads/writes: time the whole function body via a wrapper
for fn, args, call in (
        ("dla_data_write", "void *driver_context, void *task_data,\n\t\t\t\tvoid *src, uint64_t dst,\n\t\t\t\tuint32_t size, uint64_t offset",
         "driver_context, task_data, src, dst, size, offset"),
        ("dla_data_read", "void *driver_context, void *task_data,\n\t\t\t\tuint64_t src, void *dst,\n\t\t\t\tuint32_t size, uint64_t offset",
         "driver_context, task_data, src, dst, size, offset")):
    sub(f"int32_t {fn}({args})\n{{", f"static int32_t {fn}_body({args});\n"
        f"int32_t {fn}({args})\n{{\n\tu64 t = nvp_cyc();\n\tint32_t r = {fn}_body({call});\n\n"
        f"\tnvp.data += nvp_cyc() - t;\n\tnvp.ndata++;\n\treturn r;\n}}\n\n"
        f"static int32_t {fn}_body({args})\n{{")

sub("""	nvdla_dev->task = task;
""", """	u64 t0, t1, tw;

	memset(&nvp, 0, sizeof(nvp));
	t0 = nvp_cyc();
	nvdla_dev->task = task;
""")
sub("""	err = dla_execute_task(nvdla_dev->engine_context, (void *)task, nvdla_dev->config_data);
	if (err) {""", """	err = dla_execute_task(nvdla_dev->engine_context, (void *)task, nvdla_dev->config_data);
	t1 = nvp_cyc();
	if (err) {""")
sub("""		wait_for_completion(&nvdla_dev->event_notifier);

		spin_lock_irqsave(&nvdla_dev->nvdla_lock, flags);

		err = dla_process_events(nvdla_dev->engine_context, &task_complete);

		spin_unlock_irqrestore(&nvdla_dev->nvdla_lock, flags);
""", """		tw = nvp_cyc();
		wait_for_completion(&nvdla_dev->event_notifier);
		nvp.wait += nvp_cyc() - tw;

		tw = nvp_cyc();
		spin_lock_irqsave(&nvdla_dev->nvdla_lock, flags);

		err = dla_process_events(nvdla_dev->engine_context, &task_complete);

		spin_unlock_irqrestore(&nvdla_dev->nvdla_lock, flags);
		nvp.proc += nvp_cyc() - tw;
		nvp.nwake++;
""")
sub("""	pr_debug("Task complete\\n");
	dla_clear_task(nvdla_dev->engine_context);

	return err;""", """	pr_debug("Task complete\\n");
	dla_clear_task(nvdla_dev->engine_context);
	printk(KERN_INFO "NVPROF tot=%llu exec=%llu wait=%llu proc=%llu isr=%llu nirq=%u nwake=%u "
	       "nlog=%u log=%llu nreg=%u reg=%llu ndata=%u data=%llu\\n",
	       nvp_cyc() - t0, t1 - t0, nvp.wait, nvp.proc, nvp.isr, nvp.nirq, nvp.nwake,
	       nvp.nlog, nvp.log, nvp.nreg, nvp.reg, nvp.ndata, nvp.data);

	return err;""")

open(path, "w").write(src)
print("patched", path)
