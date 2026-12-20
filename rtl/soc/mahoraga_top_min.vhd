-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Minimal Standalone Top-Level Wrapper (NEORV32-Style Toggles)
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use work.mahoraga_pkg.all;

entity mahoraga_top_min is
  generic (
    INT_IMEM_EN    : boolean := true;
    INT_DMEM_EN    : boolean := true;
    IMEM_ADDR_W    : natural := 10;
    DMEM_ADDR_W    : natural := 12;
    IMEM_INIT_FILE : string  := "";
    DMEM_INIT_FILE : string  := "";
    G_FU_DIV_EN      : boolean := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN;
    G_ALU_LATENCY    : integer range 1 to 2 := 2;
    G_BUNDLE_W       : integer := 128;
    G_PRIV_EN        : boolean := false;
    G_MMU_EN         : boolean := false;
    G_TLB_ENTRIES    : integer := 16;
    G_CACHE_EN       : boolean := false;
    G_ICACHE_KB      : natural := 4;
    G_DCACHE_KB      : natural := 4;
    G_ATOMIC_EN      : boolean := false;
    G_BP_EN          : boolean := false;
    G_BTB_ENTRIES    : natural := 64;
    G_SMT_EN         : boolean := false
  );
  port (
    clk_i       : in  std_logic;
    rst_i       : in  std_logic;
    -- External IMEM (used when INT_IMEM_EN = false)
    imem_req_o  : out imem_req_t;
    imem_rsp_i  : in  imem_rsp_t := (rdata => (others => '0'), ready => '1', err => '0');
    -- External DMEM (used when INT_DMEM_EN = false)
    dmem_req_o  : out dmem_req_arr_t;
    dmem_rsp_i  : in  dmem_rsp_arr_t := (others => (rdata => (others => '0'), ready => '1', err => '0'));
    -- External diagnostic / event
    ext_wcoll_i       : in  std_logic := '0';
    event_i           : in  std_logic := '0';
    irq_timer_i       : in  std_logic := '0';
    irq_ext_i         : in  std_logic := '0';
    imem_fault_i      : in  std_logic := '0';
    dmem_fault_i      : in  std_logic := '0';
    dmem_fault_addr_i : in  xlen_t := (others => '0');
    -- Status & Trace
    halted_o    : out std_logic;
    dbg_val_o   : out std_logic;
    dbg_pc_o    : out xlen_t;
    dbg_rf_we_o : out std_logic;
    dbg_rf_wa_o : out rf_idx_t;
    dbg_rf_wd_o : out xlen_t;
    dbg_flags_o : out flags_t;
    dbg_moves_o : out std_logic_vector(NUM_BUSES-1 downto 0)
  );
end entity mahoraga_top_min;

architecture rtl of mahoraga_top_min is
  signal core_imem_req : imem_req_t;
  signal core_imem_rsp : imem_rsp_t;
  signal mem_imem_req  : imem_req_t;
  signal mem_imem_rsp  : imem_rsp_t;
  signal core_dmem_req : dmem_req_arr_t;
  signal core_dmem_rsp : dmem_rsp_arr_t;
  signal mem_dmem_req  : dmem_req_arr_t;
  signal mem_dmem_rsp  : dmem_rsp_arr_t;
  signal core_fence_i  : std_logic := '0';
  signal int_wcoll     : std_logic := '0';
  signal core_wcoll    : std_logic;
begin

  imem_req_o <= mem_imem_req;
  dmem_req_o <= mem_dmem_req;
  core_wcoll <= int_wcoll when INT_DMEM_EN else ext_wcoll_i;

  u_icache : entity work.cache_icache
    generic map (
      G_CACHE_EN  => G_CACHE_EN,
      G_ICACHE_KB => G_ICACHE_KB,
      G_BUNDLE_W  => G_BUNDLE_W
    )
    port map (
      clk_i      => clk_i,
      rst_i      => rst_i,
      fence_i_i  => core_fence_i,
      core_req_i => core_imem_req,
      core_rsp_o => core_imem_rsp,
      mem_req_o  => mem_imem_req,
      mem_rsp_i  => mem_imem_rsp,
      hit_o      => open,
      miss_o     => open
    );

  gen_dcache : for i in 0 to N_LSU - 1 generate
    u_dcache : entity work.cache_dcache
      generic map (
        G_CACHE_EN  => G_CACHE_EN,
        G_DCACHE_KB => G_DCACHE_KB
      )
      port map (
        clk_i      => clk_i,
        rst_i      => rst_i,
        flush_i    => core_fence_i,
        core_req_i => core_dmem_req(i),
        core_rsp_o => core_dmem_rsp(i),
        mem_req_o  => mem_dmem_req(i),
        mem_rsp_i  => mem_dmem_rsp(i),
        hit_o      => open,
        miss_o     => open
      );
  end generate gen_dcache;

  gen_int_imem : if INT_IMEM_EN generate
    u_imem : entity work.mem_imem
      generic map (
        G_ADDR_W    => IMEM_ADDR_W,
        G_BUNDLE_W  => G_BUNDLE_W,
        G_INIT_FILE => IMEM_INIT_FILE
      )
      port map (
        clk_i => clk_i,
        req_i => mem_imem_req,
        rsp_o => mem_imem_rsp
      );
  end generate gen_int_imem;

  gen_ext_imem : if not INT_IMEM_EN generate
    mem_imem_rsp <= imem_rsp_i;
  end generate gen_ext_imem;

  gen_int_dmem : if INT_DMEM_EN generate
    u_dmem : entity work.mem_dmem_tdp
      generic map (
        G_ADDR_W    => DMEM_ADDR_W,
        G_INIT_FILE => DMEM_INIT_FILE
      )
      port map (
        clk_i   => clk_i,
        req_i   => mem_dmem_req,
        rsp_o   => mem_dmem_rsp,
        wcoll_o => int_wcoll
      );
  end generate gen_int_dmem;

  gen_ext_dmem : if not INT_DMEM_EN generate
    mem_dmem_rsp <= dmem_rsp_i;
  end generate gen_ext_dmem;

  u_core : entity work.mahoraga_core
    generic map (
      G_FU_DIV_EN      => G_FU_DIV_EN,
      G_RF_INDIRECT_EN => G_RF_INDIRECT_EN,
      G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
      G_ALU_LATENCY    => G_ALU_LATENCY,
      G_BUNDLE_W       => G_BUNDLE_W,
      G_PRIV_EN        => G_PRIV_EN,
      G_MMU_EN         => G_MMU_EN,
      G_TLB_ENTRIES    => G_TLB_ENTRIES,
      G_CACHE_EN       => G_CACHE_EN,
      G_ICACHE_KB      => G_ICACHE_KB,
      G_DCACHE_KB      => G_DCACHE_KB,
      G_ATOMIC_EN      => G_ATOMIC_EN,
      G_BP_EN          => G_BP_EN,
      G_BTB_ENTRIES    => G_BTB_ENTRIES,
      G_SMT_EN         => G_SMT_EN
    )
    port map (
      clk_i       => clk_i,
      rst_i       => rst_i,
      imem_req_o  => core_imem_req,
      imem_rsp_i  => core_imem_rsp,
      dmem_req_o  => core_dmem_req,
      dmem_rsp_i  => core_dmem_rsp,
      lsu_wcoll_i       => core_wcoll,
      event_i           => event_i,
      irq_timer_i       => irq_timer_i,
      irq_ext_i         => irq_ext_i,
      imem_fault_i      => imem_fault_i,
      dmem_fault_i      => dmem_fault_i,
      dmem_fault_addr_i => dmem_fault_addr_i,
      halted_o    => halted_o,
      dbg_val_o   => dbg_val_o,
      dbg_pc_o    => dbg_pc_o,
      dbg_rf_we_o => dbg_rf_we_o,
      dbg_rf_wa_o => dbg_rf_wa_o,
      dbg_rf_wd_o => dbg_rf_wd_o,
      dbg_flags_o => dbg_flags_o,
      dbg_moves_o => dbg_moves_o,
      fence_i_o   => core_fence_i
    );

end architecture rtl;
