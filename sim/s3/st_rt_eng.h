// S3 check 2: C++ driver of the Verilated st_rt model (st_ce + st_mem + DDR2 model). Real time on a picosecond grid: the base clock
// (ST_BASE MHz, default 34) and ui_clk (75 MHz) are asynchronous. One call of edge() = one machine edge: it applies the machine's
// mem_* signals as they are before that edge, runs base and ui clocks until the clock enable grants the edge, and returns the
// number of base clocks it took and dout / rom_dout as they are after the granted base edge.
#pragma once
#include "Vst_rt.h"
#include "verilated.h"
#include <cstdint>
#include <cstdlib>

struct StRt {
    VerilatedContext* ctx;   // its own context: two models in one context must not share the name TOP (Verilator 5.0x aborts)
    Vst_rt* m;
    double half_b, half_u, tb, tu;
    bool base_hi = false;
    uint16_t dout = 0, rom_dout = 0;
    uint64_t base_clks = 0, edges = 0;
    double f_base;

    StRt() {
        ctx = new VerilatedContext;
        m = new Vst_rt{ctx, "st_rt"};
        f_base = getenv("ST_BASE") ? atof(getenv("ST_BASE")) : 34.0;
        half_b = 0.5e6 / f_base;        // ps
        half_u = 0.5e6 / 75.0;
        tb = half_b; tu = half_u * 0.37;   // the two clocks start out of phase
        m->clk = 0; m->ui_clk = 0; m->rst = 1; m->flush = 1;
        m->m_en = 0; m->req = 0; m->we = 0; m->ds = 0; m->addr = 0; m->din = 0; m->rom_oe = 0; m->rom_addr = 0;
        m->eval();
        // power-on: reset for 10 base clocks, then the cache clears its tags (flush) for 2600 base clocks; the machine has not started
        for (int i = 0; i < 2700; i++) {
            if (i == 10) m->rst = 0;
            if (i == 2600) m->flush = 0;
            run_one_base();
        }
    }
    ~StRt() { m->final(); delete m; delete ctx; }

    // one base clock: all ui_clk toggles up to its rising edge, the rising edge, then the falling edge
    void run_one_base() {
        for (int ph = 0; ph < 2; ph++) {
            while (tu <= tb) { m->ui_clk = !m->ui_clk; m->eval(); tu += half_u; }
            m->clk = (ph == 0); m->eval(); tb += half_b;
        }
    }

    int edge(bool m_en, bool req, bool we, int ds, uint32_t addr, uint16_t din, bool rom_oe, uint32_t rom_addr) {
        m->m_en = m_en; m->req = req; m->we = we; m->ds = ds; m->addr = addr; m->din = din;
        m->rom_oe = rom_oe; m->rom_addr = rom_addr;
        m->eval();
        int nb = 0;
        for (;;) {
            if (tu <= tb) { m->ui_clk = !m->ui_clk; m->eval(); tu += half_u; continue; }
            if (!base_hi) {                       // rising edge: ce as it is before the edge is the machine's clock enable
                bool is_edge = m->ce;
                m->clk = 1; m->eval(); base_hi = true; tb += half_b; nb++;
                if (is_edge) break;
            } else { m->clk = 0; m->eval(); base_hi = false; tb += half_b; }
        }
        base_clks += nb; edges++;
        dout = m->dout; rom_dout = m->rom_dout;
        return nb;
    }
};
