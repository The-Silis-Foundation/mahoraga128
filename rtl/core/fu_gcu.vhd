-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Global Control Unit (PC, Flags, REPEAT, table_jump, CSRs)
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_gcu is
  generic (
    G_DIV_EN         : boolean := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN
  );
  port (
    clk_i        : in  std_logic;
    rst_i        : in  std_logic;
    stall_i      : in  std_logic;
    -- Transport bus operand/trigger ports
    a_we_i       : in  std_logic;
    a_data_i     : in  xlen_t;
    trig_we_i    : in  std_logic;
    trig_op_i    : in  std_logic_vector(2 downto 0);
    trig_b_i     : in  xlen_t;
    -- Bundle-level control from decoded instruction
    bundle_val_i : in  std_logic;
    repeat_i     : in  std_logic_vector(3 downto 0);
    halt_i       : in  std_logic;
    -- Flag updates from ALU_SWAR units (0..N_ALU_SWAR-1)
    alu_fwe_i    : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fz_i     : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fc_i     : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fany_i   : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fall_i   : in  std_logic_vector(0 to N_ALU_SWAR-1);
    -- Native BOOL_RF write ports (from transport buses DST_B0 / DST_B1)
    b0_we_i      : in  std_logic := '0';
    b0_data_i    : in  std_logic := '0';
    b1_we_i      : in  std_logic := '0';
    b1_data_i    : in  std_logic := '0';
    -- Diagnostic / fault inputs
    lsu_wcoll_i  : in  std_logic;
    mem_err_i    : in  std_logic;
    event_i      : in  std_logic;
    -- Outputs to buses & fetch pipeline
    flags_o      : out flags_t;
    pc_fetch_o   : out xlen_t;
    pc_exec_o    : out xlen_t;
    csr_rdata_o  : out xlen_t;
    redirect_o   : out std_logic;
    rep_hold_o   : out std_logic;
    halted_o     : out std_logic;
    rf_sink_en_o : out std_logic;
    rf_sink_idx_o: out rf_idx_t
  );
end entity fu_gcu;

architecture rtl of fu_gcu is
  constant PC_INC : unsigned(XLEN-1 downto 0) := to_unsigned(INST_WIDTH / 8, XLEN);

  -- CSR Addresses
  constant CSR_STATUS  : natural := CSR_STATUS_ADDR;
  constant CSR_FLAGS   : natural := CSR_FLAGS_ADDR;
  constant CSR_LINK    : natural := CSR_LINK_ADDR;
  constant CSR_RF_SINK : natural := CSR_RF_SINK_ADDR;
  constant CSR_MFEAT0  : natural := CSR_MFEAT0_ADDR;
  constant CSR_MFEAT1  : natural := CSR_MFEAT1_ADDR;
  -- v1+ Context Window CSR Range (0x40..0x5F) reserved for precise fault/IRQ save-restore

  signal op_a_reg        : xlen_t := (others => '0');
  signal pc_fetch_reg    : xlen_t := (others => '0');
  signal pc_exec_reg     : xlen_t := (others => '0');
  signal link_reg        : xlen_t := (others => '0');
  signal tbl_base_reg    : xlen_t := (others => '0');
  signal tbl_stride_reg  : unsigned(3 downto 0) := to_unsigned(4, 4);
  signal tbl_jump_pend   : std_logic := '0';
  signal tbl_idx_reg     : xlen_t := (others => '0');
  signal rf_sink_en_reg  : std_logic := '0';
  signal rf_sink_idx_reg : rf_idx_t := (others => '0');

  signal flags_reg      : flags_t := FLAGS_ZERO;
  signal rep_cnt_reg    : unsigned(3 downto 0) := (others => '0');
  signal halted_reg     : std_logic := '0';
  signal wcoll_sticky   : std_logic := '0';
  signal err_sticky     : std_logic := '0';
  signal csr_rdata_reg  : xlen_t := (others => '0');

  -- Registered redirect pipeline (matches 1-cycle registered FU boundary)
  signal redir_pend_reg : std_logic := '0';
  signal redir_pc_reg   : xlen_t := (others => '0');

  function build_mfeat0 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    v(31 downto 24) := std_logic_vector(to_unsigned(XLEN, 8));
    v(23 downto 16) := std_logic_vector(to_unsigned(NUM_BUSES, 8));
    v(15 downto 12) := std_logic_vector(to_unsigned(N_ALU_SWAR, 4));
    v(11 downto 8)  := std_logic_vector(to_unsigned(N_LSU, 4));
    v(7 downto 4)   := std_logic_vector(to_unsigned(N_SHIFT_PERM, 4));
    v(3 downto 0)   := std_logic_vector(to_unsigned(N_MUL_DIV, 4));
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

  function build_mfeat1 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    if G_RF_INDIRECT_EN then v(0) := '1'; end if;
    if G_DIV_EN         then v(1) := '1'; end if;
    if G_SWAR_NIBBLE_EN then v(2) := '1'; end if;
    if FU_AMO_EN      then v(3) := '1'; end if;
    if FU_MMU_EN      then v(4) := '1'; end if;
    if FU_FPU_F_EN    then v(5) := '1'; end if;
    if FU_FPU_D_EN    then v(6) := '1'; end if;
    if FU_TIMED_IO_EN then v(7) := '1'; end if;
    v(15 downto 8) := std_logic_vector(to_unsigned(RF_NUM_REGS, 8));
    v(23 downto 16) := std_logic_vector(to_unsigned(N_GCU, 8));
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

begin

  flags_o     <= flags_reg;
  pc_fetch_o  <= pc_fetch_reg;
  pc_exec_o   <= pc_exec_reg;
  csr_rdata_o <= csr_rdata_reg;
  redirect_o  <= redir_pend_reg;
  rep_hold_o    <= '1' when (rep_cnt_reg = 1) else '0'; -- signals last repeat cycle
  halted_o      <= halted_reg;
  rf_sink_en_o  <= rf_sink_en_reg;
  rf_sink_idx_o <= rf_sink_idx_reg;

  process (clk_i)
    variable v_csr_addr : natural;
    variable v_status   : xlen_t;
    variable v_flags_v  : xlen_t;
    variable v_target   : xlen_t;
    variable v_trig_br  : boolean;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg       <= (others => '0');
        pc_fetch_reg   <= (others => '0');
        pc_exec_reg    <= (others => '0');
        link_reg       <= (others => '0');
        tbl_base_reg    <= (others => '0');
        tbl_stride_reg  <= to_unsigned(4, 4);
        tbl_jump_pend   <= '0';
        tbl_idx_reg     <= (others => '0');
        rf_sink_en_reg  <= '0';
        rf_sink_idx_reg <= (others => '0');
        flags_reg      <= FLAGS_ZERO;
        rep_cnt_reg    <= (others => '0');
        halted_reg     <= '0';
        wcoll_sticky   <= '0';
        err_sticky     <= '0';
        csr_rdata_reg  <= (others => '0');
        redir_pend_reg <= '0';
        redir_pc_reg   <= (others => '0');
      else
        -- Latch sticky diagnostics
        if lsu_wcoll_i = '1' then
          wcoll_sticky <= '1';
        end if;
        if mem_err_i = '1' then
          err_sticky <= '1';
        end if;

        if stall_i = '0' then
          -- Update architectural flags & native BOOL_RF
        flags_reg.event <= event_i;
        for i in N_ALU_SWAR-1 downto 0 loop
          if alu_fwe_i(i) = '1' then
            flags_reg.z     <= alu_fz_i(i);
            flags_reg.c     <= alu_fc_i(i);
            flags_reg.any_f <= alu_fany_i(i);
            flags_reg.all_f <= alu_fall_i(i);
          end if;
        end loop;
        if b0_we_i = '1' then
          flags_reg.b0 <= b0_data_i;
        end if;
        if b1_we_i = '1' then
          flags_reg.b1 <= b1_data_i;
        end if;

        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;

        -- Default clear redirect pulse
        redir_pend_reg <= '0';
        tbl_jump_pend  <= '0';
        v_trig_br      := false;
        v_target       := trig_b_i;

        -- Stage 2 of registered TBL_JUMP (breaks RF->BUS6->shift+add->PC path)
        if tbl_jump_pend = '1' then
          v_target := std_logic_vector(
            unsigned(tbl_base_reg) + shift_left(unsigned(tbl_idx_reg), to_integer(tbl_stride_reg))
          );
          redir_pend_reg <= '1';
          redir_pc_reg   <= v_target;
          v_trig_br      := true;
        -- GCU Trigger operations
        elsif trig_we_i = '1' then
          case trig_op_i is
            when GCU_OP_JUMP =>
              redir_pend_reg <= '1';
              redir_pc_reg   <= v_target;
              v_trig_br      := true;

            when GCU_OP_CALL =>
              link_reg       <= std_logic_vector(unsigned(pc_exec_reg) + PC_INC);
              redir_pend_reg <= '1';
              redir_pc_reg   <= v_target;
              v_trig_br      := true;

            when GCU_OP_TBL_BASE =>
              tbl_base_reg   <= trig_b_i;
              tbl_stride_reg <= unsigned(op_a_reg(3 downto 0));

            when GCU_OP_TBL_JUMP =>
              tbl_jump_pend <= '1';
              tbl_idx_reg   <= trig_b_i;

            when GCU_OP_CSR_RD =>
              v_csr_addr := to_integer(unsigned(trig_b_i(4 downto 0)));
              case v_csr_addr is
                when CSR_STATUS =>
                  v_status := (others => '0');
                  v_status(0) := wcoll_sticky;
                  v_status(1) := halted_reg;
                  v_status(2) := err_sticky;
                  csr_rdata_reg <= v_status;
                when CSR_FLAGS =>
                  v_flags_v := (others => '0');
                  v_flags_v(0) := flags_reg.z;
                  v_flags_v(1) := flags_reg.c;
                  v_flags_v(2) := flags_reg.any_f;
                  v_flags_v(3) := flags_reg.all_f;
                  v_flags_v(4) := flags_reg.event;
                  v_flags_v(5) := flags_reg.b0;
                  v_flags_v(6) := flags_reg.b1;
                  csr_rdata_reg <= v_flags_v;
                when CSR_LINK =>
                  csr_rdata_reg <= link_reg;
                when CSR_RF_SINK =>
                  csr_rdata_reg <= (others => '0');
                  csr_rdata_reg(6) <= rf_sink_en_reg;
                  csr_rdata_reg(RF_ADDR_W-1 downto 0) <= rf_sink_idx_reg;
                when CSR_MFEAT0 =>
                  csr_rdata_reg <= build_mfeat0;
                when CSR_MFEAT1 =>
                  csr_rdata_reg <= build_mfeat1;
                when others =>
                  csr_rdata_reg <= (others => '0');
              end case;

            when GCU_OP_CSR_WR =>
              v_csr_addr := to_integer(unsigned(trig_b_i(4 downto 0)));
              if v_csr_addr = CSR_STATUS then
                if op_a_reg(0) = '0' then
                  wcoll_sticky <= '0';
                end if;
                if op_a_reg(2) = '0' then
                  err_sticky <= '0';
                end if;
              elsif v_csr_addr = CSR_RF_SINK then
                rf_sink_en_reg  <= op_a_reg(6);
                rf_sink_idx_reg <= op_a_reg(RF_ADDR_W-1 downto 0);
              end if;

            when others =>
              null;
          end case;
        end if;
        end if; -- stall_i = '0'

        -- Halt & PC / REPEAT progression
        if stall_i = '0' and halted_reg = '0' then
          if v_trig_br then
            -- Branch triggered this cycle: redirect next cycle, cancel repeat
            rep_cnt_reg  <= (others => '0');
            pc_fetch_reg <= v_target;
          elsif bundle_val_i = '1' and halt_i = '1' and rep_cnt_reg = 0 then
            halted_reg <= '1';
          elsif bundle_val_i = '1' and rep_cnt_reg /= 0 then
            rep_cnt_reg <= rep_cnt_reg - 1;
            if rep_cnt_reg = 1 then
              -- Last repeat iteration: advance fetch PC
              pc_exec_reg  <= pc_fetch_reg;
              pc_fetch_reg <= std_logic_vector(unsigned(pc_fetch_reg) + PC_INC);
            end if;
          elsif bundle_val_i = '1' and unsigned(repeat_i) /= 0 then
            -- Start REPEAT loop: hold current bundle for repeat_i more cycles
            rep_cnt_reg <= unsigned(repeat_i);
          else
            pc_exec_reg  <= pc_fetch_reg;
            pc_fetch_reg <= std_logic_vector(unsigned(pc_fetch_reg) + PC_INC);
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
