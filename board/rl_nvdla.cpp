// See rl_nvdla.h. Mirrors NV_NVDLA/sw/umd/apps/runtime (RuntimeTest.cpp:
// load, initEMU, allocate/bind tensors, submit; TestUtils.cpp createImageCopy
// and DlaImage.cpp getAddrOffset for the tensor layouts), without the
// image-file round trips.
#include "rl_nvdla.h"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

#include <cstdlib>

#include "nvdla/IRuntime.h"

// RL_NVPROF=1: split each classify into input quantization and the runtime's
// submit() (ioctl + driver + NVDLA), summed and printed at close (2026-12-03).
static inline uint64_t rl_cyc()
{
#if defined(__riscv)
    uint64_t c;
    __asm__ __volatile__("rdcycle %0" : "=r"(c));
    return c;
#else
    return 0;
#endif
}

struct rl_nvdla {
    bool prof = false;
    uint64_t n_cls = 0, cyc_quant = 0, cyc_submit = 0, cyc_out = 0;
    nvdla::IRuntime *rt = nullptr;
    std::vector<NvU8> loadable;
    nvdla::IRuntime::NvDlaTensor in{}, out{};
    void *in_h = nullptr, *out_h = nullptr;
    NvU8 *in_buf = nullptr, *out_buf = nullptr;
    std::vector<void *> outs_h;      // rotating outputs; [0] = out_h
    std::vector<NvU8 *> outs_buf;
    unsigned bound = 0;              // output buffer bound now
};

// Byte offset of element (w, h, c) in an int8 tensor (DlaImage::getAddrOffset).
static long offset(const nvdla::IRuntime::NvDlaTensor &t, unsigned w, unsigned h, unsigned c)
{
    switch (t.pixelFormat) {
    case NVDLA_PIXEL_FORMAT_R8:
        return (long)h * t.stride[1] + w;
    case NVDLA_PIXEL_FORMAT_FEATURE:      // D_F8_CxHWx_x32_I
        return (long)(c / 32) * t.stride[2] + (long)h * t.stride[1] + w * 32 + c % 32;
    case NVDLA_PIXEL_FORMAT_FEATURE_X8:   // D_F8_CxHWx_x8_I
        return (long)(c / 8) * t.stride[2] + (long)h * t.stride[1] + w * 8 + c % 8;
    default:
        return -1;
    }
}

extern "C" rl_nvdla *rl_nvdla_open(const char *path, int instance)
{
    rl_nvdla *n = new rl_nvdla;
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "rl_nvdla: cannot open %s\n", path);
        delete n;
        return nullptr;
    }
    fseek(f, 0, SEEK_END);
    n->loadable.resize(ftell(f));
    fseek(f, 0, SEEK_SET);
    size_t got = fread(n->loadable.data(), 1, n->loadable.size(), f);
    fclose(f);
    int nin = 0, nout = 0;
    const char *what = nullptr;
    if (got != n->loadable.size()) what = "short read of the loadable";
    else if (!(n->rt = nvdla::createRuntime())) what = "createRuntime";
    else if (!n->rt->load(n->loadable.data(), instance)) what = "load";
    else if (!n->rt->initEMU()) what = "initEMU";
    else if (n->rt->getNumInputTensors(&nin) != NvDlaSuccess || nin != 1) what = "input tensors";
    else if (n->rt->getNumOutputTensors(&nout) != NvDlaSuccess || nout != 1) what = "output tensors";
    else if (n->rt->getInputTensorDesc(0, &n->in) != NvDlaSuccess) what = "getInputTensorDesc";
    else if (n->rt->getOutputTensorDesc(0, &n->out) != NvDlaSuccess) what = "getOutputTensorDesc";
    else if (n->in.dataType != NVDLA_DATA_TYPE_INT8 || n->out.dataType != NVDLA_DATA_TYPE_INT8)
        what = "int8 tensors expected";
    else if (n->in.dims.w != 28 || n->in.dims.h != 28 || n->in.dims.c != 1 || n->out.dims.c < 10)
        what = "unexpected tensor shape (want 1x28x28 in, >= 10 channels out)";
    else if (offset(n->in, 0, 0, 0) < 0 || offset(n->out, 0, 0, 0) < 0) what = "unsupported tensor layout";
    else if (n->rt->allocateSystemMemory(&n->in_h, n->in.bufferSize, (void **)&n->in_buf) != NvDlaSuccess)
        what = "allocate input";
    else if (n->rt->allocateSystemMemory(&n->out_h, n->out.bufferSize, (void **)&n->out_buf) != NvDlaSuccess)
        what = "allocate output";
    else if (!n->rt->bindInputTensor(0, n->in_h) || !n->rt->bindOutputTensor(0, n->out_h)) what = "bind";
    if (what) {
        fprintf(stderr, "rl_nvdla: %s failed\n", what);
        rl_nvdla_close(n);
        return nullptr;
    }
    memset(n->in_buf, 0, n->in.bufferSize);
    n->outs_h.push_back(n->out_h);
    n->outs_buf.push_back(n->out_buf);
    n->prof = getenv("RL_NVPROF") != nullptr;
    return n;
}

extern "C" int rl_nvdla_set_outputs(rl_nvdla *n, unsigned k)
{
    if (k < 1 || k > 128) return -1;
    while (n->outs_h.size() < k) {
        void *h = nullptr;
        NvU8 *b = nullptr;
        if (n->rt->allocateSystemMemory(&h, n->out.bufferSize, (void **)&b) != NvDlaSuccess) {
            fprintf(stderr, "rl_nvdla: allocate output %zu failed\n", n->outs_h.size());
            return -1;
        }
        memset(b, 0, n->out.bufferSize);
        n->outs_h.push_back(h);
        n->outs_buf.push_back(b);
    }
    return 0;
}

extern "C" int rl_nvdla_classify_to(rl_nvdla *n, unsigned b, const uint8_t *px, int8_t *out)
{
    if (b >= n->outs_h.size()) return -1;
    uint64_t t0 = n->prof ? rl_cyc() : 0;
    for (unsigned h = 0; h < 28; h++)
        for (unsigned w = 0; w < 28; w++)
            n->in_buf[offset(n->in, w, h, 0)] =
                (NvU8)(NvS8)std::floor(px[28 * h + w] * 127.0 / 255.0 + 0.5);
    if (b != n->bound) {
        if (!n->rt->bindOutputTensor(0, n->outs_h[b])) return -1;
        n->bound = b;
    }
    uint64_t t1 = n->prof ? rl_cyc() : 0;
    if (!n->rt->submit()) return -1;
    uint64_t t2 = n->prof ? rl_cyc() : 0;
    const NvU8 *ob = n->outs_buf[b];
    for (unsigned c = 0; c < 10; c++) out[c] = (int8_t)ob[offset(n->out, 0, 0, c)];
    if (n->prof) {
        n->n_cls++;
        n->cyc_quant += t1 - t0;
        n->cyc_submit += t2 - t1;
        n->cyc_out += rl_cyc() - t2;
    }
    return 0;
}

extern "C" int rl_nvdla_classify(rl_nvdla *n, const uint8_t *px, int8_t *out)
{
    return rl_nvdla_classify_to(n, n->bound, px, out);
}

extern "C" void *rl_nvdla_output_buf(rl_nvdla *n, unsigned b)
{
    return b < n->outs_buf.size() ? n->outs_buf[b] + offset(n->out, 0, 0, 0) : nullptr;
}

extern "C" void rl_nvdla_put_logits(rl_nvdla *n, unsigned b, const int8_t *logits)
{
    NvU8 *ob = n->outs_buf[b];
    for (unsigned c = 0; c < 10; c++) ob[offset(n->out, 0, 0, c)] = (NvU8)logits[c];
}

extern "C" void *rl_nvdla_output(rl_nvdla *n, uint32_t *group, uint32_t *surf_stride)
{
    *group = n->out.pixelFormat == NVDLA_PIXEL_FORMAT_FEATURE_X8 ? 8 : 32;
    *surf_stride = n->out.stride[2];
    return n->out_buf + offset(n->out, 0, 0, 0);
}

extern "C" void rl_nvdla_describe(rl_nvdla *n)
{
    const nvdla::IRuntime::NvDlaTensor &t = n->out;
    fprintf(stderr, "RLDBG out tensor: n=%u c=%u h=%u w=%u fmt=%d bufferSize=%llu stride=[%u %u %u %u] "
                    "offset(c=0)=%ld offset(c=8)=%ld\n",
            (unsigned)t.dims.n, (unsigned)t.dims.c, (unsigned)t.dims.h, (unsigned)t.dims.w, (int)t.pixelFormat,
            (unsigned long long)t.bufferSize, (unsigned)t.stride[0], (unsigned)t.stride[1], (unsigned)t.stride[2],
            (unsigned)t.stride[3], offset(t, 0, 0, 0), offset(t, 0, 0, 8));
}

extern "C" void rl_nvdla_close(rl_nvdla *n)
{
    if (!n) return;
    if (n->prof && n->n_cls)
        fprintf(stderr, "NVPROF_UMD cells=%llu quant=%llu submit=%llu out=%llu (cycles per cell)\n",
                (unsigned long long)n->n_cls, (unsigned long long)(n->cyc_quant / n->n_cls),
                (unsigned long long)(n->cyc_submit / n->n_cls), (unsigned long long)(n->cyc_out / n->n_cls));
    if (n->rt) {
        if (n->in_h) n->rt->freeSystemMemory(n->in_h, n->in.bufferSize);
        if (n->out_h) n->rt->freeSystemMemory(n->out_h, n->out.bufferSize);
        for (size_t i = 1; i < n->outs_h.size(); i++) n->rt->freeSystemMemory(n->outs_h[i], n->out.bufferSize);
        n->rt->stopEMU();
        n->rt->unload();
    }
    delete n;
}
