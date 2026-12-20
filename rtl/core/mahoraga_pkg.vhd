-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Core Architecture Package
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package mahoraga_pkg is

  -- ---------------------------------------------------------------------------
  -- Baseline Datapath & Bundle Parameters
  -- ---------------------------------------------------------------------------
  constant XLEN           : natural := 32;
  constant NUM_BUSES      : natural := 8;
  constant INST_WIDTH     : natural := 128;

  -- Shared Register File Parameters (Split Dual-Bank: RF_A r0..31 2R/1W + RF_B r32..63 2R/1W)
  constant RF_NUM_REGS    : natural := 64;
  constant RF_ADDR_W      : natural := 6;
  constant RF_READ_PORTS  : natural := 4;
  constant RF_WRITE_PORTS : natural := 2;
  constant RF_INDIRECT_EN : boolean := true;
  constant RF_SINK_IDX    : integer := -1; -- -1 = disabled; 0 or 32 = suppress writes to that reg

  -- Coarse-Grained Functional Unit Multiplicity & Enables
  constant N_ALU_SWAR     : natural := 2;
  constant N_LSU          : natural := 2;
  constant N_SHIFT_PERM   : natural := 1;
  constant N_MUL_DIV      : natural := 1;
  constant N_GCU          : natural := 1;

  constant FU_DIV_EN      : boolean := true;
  constant SWAR_NIBBLE_EN : boolean := false;
  constant FU_AMO_EN      : boolean := false;
  constant FU_MMU_EN      : boolean := false;
  constant FU_FPU_F_EN    : boolean := false;
  constant FU_FPU_D_EN    : boolean := false;
  constant FU_TIMED_IO_EN : boolean := false;

  -- ---------------------------------------------------------------------------
  -- Common Subtypes & Bus-Enable Bitmasks
  -- ---------------------------------------------------------------------------
  subtype xlen_t      is std_logic_vector(XLEN-1 downto 0);
  subtype wstrb_t     is std_logic_vector(XLEN/8-1 downto 0);
  subtype inst_t      is std_logic_vector(INST_WIDTH-1 downto 0);
  subtype rf_idx_t    is std_logic_vector(RF_ADDR_W-1 downto 0);
  subtype bus_mask_t  is std_logic_vector(NUM_BUSES-1 downto 0);
  subtype lane_mode_t is std_logic_vector(1 downto 0);
  subtype guard_t     is std_logic_vector(2 downto 0);

  type xlen_arr_t     is array (natural range <>) of xlen_t;
  type rf_idx_arr_t   is array (natural range <>) of rf_idx_t;
  type bus_mask_arr_t is array (natural range <>) of bus_mask_t;

  constant BUS_MASK_ALL : bus_mask_t := (others => '1');

  -- ---------------------------------------------------------------------------
  -- Memory Interface Record Types (Strictly Memory-Free Core Boundary)
  -- ---------------------------------------------------------------------------
  type imem_req_t is record
    en   : std_logic;
    addr : xlen_t;
  end record;

  type imem_rsp_t is record
    rdata : inst_t;
    ready : std_logic;
    err   : std_logic;
  end record;

  type dmem_req_t is record
    en    : std_logic;
    we    : std_logic;
    wstrb : wstrb_t;
    addr  : xlen_t;
    wdata : xlen_t;
  end record;

  type dmem_rsp_t is record
    rdata : xlen_t;
    ready : std_logic;
    err   : std_logic;
  end record;

  type dmem_req_arr_t is array (0 to N_LSU-1) of dmem_req_t;
  type dmem_rsp_arr_t is array (0 to N_LSU-1) of dmem_rsp_t;

  constant IMEM_REQ_IDLE : imem_req_t := (en => '0', addr => (others => '0'));
  constant DMEM_REQ_IDLE : dmem_req_t := (
    en    => '0',
    we    => '0',
    wstrb => (others => '0'),
    addr  => (others => '0'),
    wdata => (others => '0')
  );

  -- ---------------------------------------------------------------------------
  -- Bundle Header & Guard Encodings
  -- ---------------------------------------------------------------------------
  constant FMT_6BUS_IMM21 : std_logic_vector(1 downto 0) := "00";
  constant FMT_8BUS_FULL  : std_logic_vector(1 downto 0) := "01";
  constant FMT_5BUS_IMM32 : std_logic_vector(1 downto 0) := "10";
  constant FMT_4BUS_IMM32 : std_logic_vector(1 downto 0) := FMT_5BUS_IMM32; -- alias

  -- CSR Addresses
  constant CSR_STATUS_ADDR  : natural := 16#00#;
  constant CSR_FLAGS_ADDR   : natural := 16#01#;
  constant CSR_LINK_ADDR    : natural := 16#02#;
  constant CSR_RF_SINK_ADDR : natural := 16#03#;
  constant CSR_MFEAT0_ADDR  : natural := 16#10#;
  constant CSR_MFEAT1_ADDR  : natural := 16#11#;

  -- Privilege levels (G_PRIV_EN = true)
  constant PRIV_U : std_logic_vector(1 downto 0) := "00";
  constant PRIV_S : std_logic_vector(1 downto 0) := "01";
  constant PRIV_M : std_logic_vector(1 downto 0) := "11";

  -- Trap / Privilege CSR Addresses (0x40..0x5F, active when G_PRIV_EN = true)
  constant CSR_MSTATUS_ADDR  : natural := 16#40#;
  constant CSR_MTVEC_ADDR    : natural := 16#41#;
  constant CSR_MEPC_ADDR     : natural := 16#42#;
  constant CSR_MCAUSE_ADDR   : natural := 16#43#;
  constant CSR_MTVAL_ADDR    : natural := 16#44#;
  constant CSR_MIE_ADDR      : natural := 16#45#;
  constant CSR_MIP_ADDR      : natural := 16#46#;
  constant CSR_MSCRATCH_ADDR : natural := 16#47#;
  constant CSR_MEDELEG_ADDR    : natural := 16#48#;
  constant CSR_MIDELEG_ADDR    : natural := 16#49#;
  -- Read-Only Hardware Topology Discovery CSRs (0x4A..0x4D, always readable)
  constant CSR_MARCH_CFG0_ADDR : natural := 16#4A#;
  constant CSR_MARCH_CFG1_ADDR : natural := 16#4B#;
  constant CSR_MARCH_CFG2_ADDR : natural := 16#4C#;
  constant CSR_MARCH_CFG3_ADDR : natural := 16#4D#;
  -- Option C Split/Merge TTA-SMT control CSRs (active when G_SMT_EN = true)
  constant CSR_SMT_MODE_ADDR   : natural := 16#4E#;
  constant CSR_HART1_PC_ADDR   : natural := 16#4F#;
  constant CSR_SSTATUS_ADDR    : natural := 16#50#;
  constant CSR_STVEC_ADDR    : natural := 16#51#;
  constant CSR_SEPC_ADDR     : natural := 16#52#;
  constant CSR_SCAUSE_ADDR   : natural := 16#53#;
  constant CSR_STVAL_ADDR    : natural := 16#54#;
  constant CSR_SSCRATCH_ADDR : natural := 16#55#;
  constant CSR_SATP_ADDR     : natural := 16#56#;

  constant LANE_1X : lane_mode_t := "00";
  constant LANE_2X : lane_mode_t := "01";
  constant LANE_4X : lane_mode_t := "10";
  constant LANE_8X : lane_mode_t := "11";

  constant GRD_ALWAYS : guard_t := "000";
  constant GRD_Z      : guard_t := "001";
  constant GRD_NZ     : guard_t := "010";
  constant GRD_B0     : guard_t := "011";
  constant GRD_NB0    : guard_t := "100";
  constant GRD_ANY    : guard_t := "101";
  constant GRD_NB1    : guard_t := "110";
  constant GRD_B1     : guard_t := "111";

  -- Legacy aliases for C/NC/ALL if referenced in older packages
  constant GRD_C      : guard_t := GRD_B0;
  constant GRD_NC     : guard_t := GRD_NB0;
  constant GRD_ALL    : guard_t := GRD_NB1;
  constant GRD_EVENT  : guard_t := GRD_B1;

  type flags_t is record
    z     : std_logic;
    c     : std_logic;
    any_f : std_logic;
    all_f : std_logic;
    event : std_logic;
    b0    : std_logic;
    b1    : std_logic;
  end record;

  constant FLAGS_ZERO : flags_t := (
    z => '0', c => '0', any_f => '0', all_f => '0', event => '0', b0 => '0', b1 => '0'
  );

  -- ---------------------------------------------------------------------------
  -- Functional Unit Operation Encodings
  -- ---------------------------------------------------------------------------
  -- ALU_SWAR (4-bit op)
  constant ALU_OP_ADD         : std_logic_vector(3 downto 0) := "0000";
  constant ALU_OP_SUB         : std_logic_vector(3 downto 0) := "0001";
  constant ALU_OP_ADD_SAT     : std_logic_vector(3 downto 0) := "0010";
  constant ALU_OP_SUB_SAT     : std_logic_vector(3 downto 0) := "0011";
  constant ALU_OP_MIN         : std_logic_vector(3 downto 0) := "0100";
  constant ALU_OP_MAX         : std_logic_vector(3 downto 0) := "0101";
  constant ALU_OP_AND         : std_logic_vector(3 downto 0) := "0110";
  constant ALU_OP_OR          : std_logic_vector(3 downto 0) := "0111";
  constant ALU_OP_XOR         : std_logic_vector(3 downto 0) := "1000";
  constant ALU_OP_NOT         : std_logic_vector(3 downto 0) := "1001";
  constant ALU_OP_CMP_EQ      : std_logic_vector(3 downto 0) := "1010";
  constant ALU_OP_CMP_LTU     : std_logic_vector(3 downto 0) := "1011";
  constant ALU_OP_CMP_LTS     : std_logic_vector(3 downto 0) := "1100";
  constant ALU_OP_SELECT_MASK : std_logic_vector(3 downto 0) := "1101";
  constant ALU_OP_CMP_GTU     : std_logic_vector(3 downto 0) := "1110";
  constant ALU_OP_CMP_GTS     : std_logic_vector(3 downto 0) := "1111";

  -- SHIFT_PERM (4-bit op)
  constant SHF_OP_SLL         : std_logic_vector(3 downto 0) := "0000";
  constant SHF_OP_SRL         : std_logic_vector(3 downto 0) := "0001";
  constant SHF_OP_SRA         : std_logic_vector(3 downto 0) := "0010";
  constant SHF_OP_ROL         : std_logic_vector(3 downto 0) := "0011";
  constant SHF_OP_ROR         : std_logic_vector(3 downto 0) := "0100";
  constant SHF_OP_BEXT        : std_logic_vector(3 downto 0) := "0101";
  constant SHF_OP_BINS        : std_logic_vector(3 downto 0) := "0110";
  constant SHF_OP_PEXT        : std_logic_vector(3 downto 0) := "0111";
  constant SHF_OP_BSWAP       : std_logic_vector(3 downto 0) := "1000";
  constant SHF_OP_SHUFFLE     : std_logic_vector(3 downto 0) := "1001";
  constant SHF_OP_ZIP         : std_logic_vector(3 downto 0) := "1010";
  constant SHF_OP_UNZIP       : std_logic_vector(3 downto 0) := "1011";
  constant SHF_OP_POPCNT      : std_logic_vector(3 downto 0) := "1100";
  constant SHF_OP_CLZ         : std_logic_vector(3 downto 0) := "1101";
  constant SHF_OP_FIRST_MATCH : std_logic_vector(3 downto 0) := "1110";

  -- MUL_DIV (4-bit op)
  constant MUL_OP_MUL         : std_logic_vector(3 downto 0) := "0000";
  constant MUL_OP_MULH        : std_logic_vector(3 downto 0) := "0001";
  constant MUL_OP_MULHU       : std_logic_vector(3 downto 0) := "0010";
  constant MUL_OP_MULHSU      : std_logic_vector(3 downto 0) := "0011";
  constant MUL_OP_MAC         : std_logic_vector(3 downto 0) := "0100";
  constant MUL_OP_DOT         : std_logic_vector(3 downto 0) := "0101";
  constant MUL_OP_DIV         : std_logic_vector(3 downto 0) := "0110";
  constant MUL_OP_DIVU        : std_logic_vector(3 downto 0) := "0111";
  constant MUL_OP_REM         : std_logic_vector(3 downto 0) := "1000";
  constant MUL_OP_REMU        : std_logic_vector(3 downto 0) := "1001";

  -- LSU (4-bit op)
  constant LSU_OP_LD_B        : std_logic_vector(3 downto 0) := "0000";
  constant LSU_OP_LD_BU       : std_logic_vector(3 downto 0) := "0001";
  constant LSU_OP_LD_H        : std_logic_vector(3 downto 0) := "0010";
  constant LSU_OP_LD_HU       : std_logic_vector(3 downto 0) := "0011";
  constant LSU_OP_LD_W        : std_logic_vector(3 downto 0) := "0100";
  constant LSU_OP_ST_B        : std_logic_vector(3 downto 0) := "0101";
  constant LSU_OP_ST_H        : std_logic_vector(3 downto 0) := "0110";
  constant LSU_OP_ST_W        : std_logic_vector(3 downto 0) := "0111";
  constant LSU_OP_LD_D        : std_logic_vector(3 downto 0) := "1000";
  constant LSU_OP_ST_D        : std_logic_vector(3 downto 0) := "1001";
  -- Hardware Atomics (G_ATOMIC_EN = true)
  constant LSU_OP_LR_W        : std_logic_vector(3 downto 0) := "1010";
  constant LSU_OP_SC_W        : std_logic_vector(3 downto 0) := "1011";
  constant LSU_OP_LR_D        : std_logic_vector(3 downto 0) := "1100";
  constant LSU_OP_SC_D        : std_logic_vector(3 downto 0) := "1101";

  -- GCU (3-bit op)
  constant GCU_OP_JUMP        : std_logic_vector(2 downto 0) := "000";
  constant GCU_OP_CALL        : std_logic_vector(2 downto 0) := "001";
  constant GCU_OP_TBL_BASE    : std_logic_vector(2 downto 0) := "010";
  constant GCU_OP_TBL_JUMP    : std_logic_vector(2 downto 0) := "011";
  constant GCU_OP_CSR_RD      : std_logic_vector(2 downto 0) := "100";
  constant GCU_OP_CSR_WR      : std_logic_vector(2 downto 0) := "101";
  constant GCU_OP_SYS         : std_logic_vector(2 downto 0) := "110";

  -- ---------------------------------------------------------------------------
  -- Global Source & Destination Socket IDs (Decoded from Per-Bus Local Maps)
  -- ---------------------------------------------------------------------------
  type src_socket_t is (
    SRC_NONE, SRC_IMM,
    SRC_RFR0, SRC_RFR1, SRC_RFR2, SRC_RFR3,
    SRC_ALU0_RES, SRC_ALU1_RES,
    SRC_SHIFT0_RES, SRC_MUL0_RES,
    SRC_LSU0_RDATA, SRC_LSU1_RDATA,
    SRC_GCU0_PC, SRC_GCU0_CSR,
    SRC_B0, SRC_B1
  );

  type dst_socket_t is (
    DST_NONE, DST_RFW0, DST_RFW1, DST_RF_IND,
    DST_B0, DST_B1,
    DST_ALU0_A, DST_ALU0_M, DST_ALU0_TRIG,
    DST_ALU1_A, DST_ALU1_M, DST_ALU1_TRIG,
    DST_SHIFT0_A, DST_SHIFT0_C, DST_SHIFT0_TRIG,
    DST_MUL0_A, DST_MUL0_TRIG,
    DST_LSU0_ADDR, DST_LSU0_WDATA, DST_LSU0_TRIG,
    DST_LSU1_ADDR, DST_LSU1_WDATA, DST_LSU1_TRIG,
    DST_GCU0_A, DST_GCU0_TRIG
  );

  -- Table-driven per-bus source socket map (8 entries per bus)
  type bus_src_map_t is array (0 to 7, 0 to 7) of src_socket_t;
  constant BUS_SRC_MAP : bus_src_map_t := (
    0 => (SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES,   SRC_ALU1_RES,   SRC_LSU0_RDATA, SRC_GCU0_CSR),
    1 => (SRC_NONE, SRC_IMM, SRC_RFR1, SRC_RFR2, SRC_ALU0_RES,   SRC_SHIFT0_RES, SRC_LSU1_RDATA, SRC_GCU0_PC),
    2 => (SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU1_RES,   SRC_SHIFT0_RES, SRC_MUL0_RES,   SRC_LSU0_RDATA),
    3 => (SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR3, SRC_ALU0_RES,   SRC_MUL0_RES,   SRC_LSU1_RDATA, SRC_B0),
    4 => (SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES,   SRC_ALU1_RES,   SRC_SHIFT0_RES, SRC_LSU0_RDATA),
    5 => (SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR3, SRC_ALU0_RES,   SRC_ALU1_RES,   SRC_MUL0_RES,   SRC_LSU1_RDATA),
    6 => (SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES,   SRC_SHIFT0_RES, SRC_LSU0_RDATA, SRC_GCU0_PC),
    7 => (SRC_NONE, SRC_IMM, SRC_RFR1, SRC_RFR3, SRC_ALU1_RES,   SRC_MUL0_RES,   SRC_LSU1_RDATA, SRC_B1)
  );

  -- Helper: evaluate 3-bit guard against current flags
  function eval_guard(g : guard_t; f : flags_t) return boolean;
  function decode_src_sock(b : natural; s : std_logic_vector(2 downto 0)) return src_socket_t;

end package mahoraga_pkg;

package body mahoraga_pkg is

  function eval_guard(g : guard_t; f : flags_t) return boolean is
  begin
    case g is
      when GRD_ALWAYS => return true;
      when GRD_Z      => return (f.z = '1');
      when GRD_NZ     => return (f.z = '0');
      when GRD_B0     => return (f.b0 = '1');
      when GRD_NB0    => return (f.b0 = '0');
      when GRD_ANY    => return (f.any_f = '1');
      when GRD_NB1    => return (f.b1 = '0');
      when GRD_B1     => return (f.b1 = '1');
      when others     => return false;
    end case;
  end function eval_guard;

  function decode_src_sock(b : natural; s : std_logic_vector(2 downto 0)) return src_socket_t is
  begin
    case b is
      when 0 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR0;      when "011" => return SRC_RFR2;
          when "100" => return SRC_ALU0_RES;  when "101" => return SRC_ALU1_RES;
          when "110" => return SRC_LSU0_RDATA;when others => return SRC_GCU0_CSR;
        end case;
      when 1 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR1;      when "011" => return SRC_RFR2;
          when "100" => return SRC_ALU0_RES;  when "101" => return SRC_SHIFT0_RES;
          when "110" => return SRC_LSU1_RDATA;when others => return SRC_GCU0_PC;
        end case;
      when 2 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR0;      when "011" => return SRC_RFR2;
          when "100" => return SRC_ALU1_RES;  when "101" => return SRC_SHIFT0_RES;
          when "110" => return SRC_MUL0_RES;  when others => return SRC_LSU0_RDATA;
        end case;
      when 3 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR0;      when "011" => return SRC_RFR3;
          when "100" => return SRC_ALU0_RES;  when "101" => return SRC_MUL0_RES;
          when "110" => return SRC_LSU1_RDATA;when others => return SRC_B0;
        end case;
      when 4 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR0;      when "011" => return SRC_RFR2;
          when "100" => return SRC_ALU0_RES;  when "101" => return SRC_ALU1_RES;
          when "110" => return SRC_SHIFT0_RES;when others => return SRC_LSU0_RDATA;
        end case;
      when 5 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR0;      when "011" => return SRC_RFR3;
          when "100" => return SRC_ALU0_RES;  when "101" => return SRC_ALU1_RES;
          when "110" => return SRC_MUL0_RES;  when others => return SRC_LSU1_RDATA;
        end case;
      when 6 =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR0;      when "011" => return SRC_RFR2;
          when "100" => return SRC_ALU0_RES;  when "101" => return SRC_SHIFT0_RES;
          when "110" => return SRC_LSU0_RDATA;when others => return SRC_GCU0_PC;
        end case;
      when others =>
        case s is
          when "000" => return SRC_NONE;      when "001" => return SRC_IMM;
          when "010" => return SRC_RFR1;      when "011" => return SRC_RFR3;
          when "100" => return SRC_ALU1_RES;  when "101" => return SRC_MUL0_RES;
          when "110" => return SRC_LSU1_RDATA;when others => return SRC_B1;
        end case;
    end case;
  end function decode_src_sock;

end package body mahoraga_pkg;
