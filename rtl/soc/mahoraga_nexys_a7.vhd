-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - Digilent Nexys A7-100T Board Wrapper
-- 100% Vendor-Independent VHDL-2008 (No Vendor Primitives)
-- Streams final dmem[0] checksum and cycle count over 115200-8N1 UART TX on halt.
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity mahoraga_nexys_a7 is
  generic (
    G_CLK_HZ       : natural := 50_000_000;
    G_BAUD         : natural := 115_200;
    IMEM_ADDR_W    : natural := 10;
    DMEM_ADDR_W    : natural := 12;
    IMEM_INIT_FILE : string  := "";
    DMEM_INIT_FILE : string  := "";
    G_EXPECTED_SUM : std_logic_vector(31 downto 0) := (others => '0');
    G_FU_DIV_EN    : boolean := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN;
    G_ALU_LATENCY  : integer range 1 to 2 := 2;
    G_PRIV_EN      : boolean := false;
    G_MMU_EN       : boolean := false;
    G_TLB_ENTRIES  : integer := 16;
    G_ATOMIC_EN    : boolean := false;
    G_BP_EN        : boolean := false;
    G_BTB_ENTRIES  : natural := 64
  );
  port (
    clk_i     : in  std_logic;                      -- 100 MHz board oscillator (E3)
    rst_ni    : in  std_logic;                      -- active-low CPU_RESETN (C12)
    uart_tx_o : out std_logic;                      -- FT2232 UART TXD_IN (D4)
    led_o     : out std_logic_vector(15 downto 0)   -- LED[15]=halt, [14]=pass, [13:0]=dmem0
  );
end entity mahoraga_nexys_a7;

architecture rtl of mahoraga_nexys_a7 is
  constant BAUD_DIV : natural := G_CLK_HZ / G_BAUD;
  constant MSG_LEN  : natural := 27; -- "SUM=XXXXXXXX CYC=YYYYYYYY\r\n"
  constant REP_CYC  : natural := G_CLK_HZ; -- repeat every ~1 second

  signal div_clk   : std_logic := '0';
  signal rst_sync  : std_logic_vector(1 downto 0) := "11";
  signal rst       : std_logic := '1';

  signal imem_req  : imem_req_t;
  signal dmem_req  : dmem_req_arr_t;
  signal halted    : std_logic := '0';
  signal dbg_val   : std_logic;
  signal dbg_pc    : xlen_t;
  signal dbg_rf_we : std_logic;
  signal dbg_rf_wa : rf_idx_t;
  signal dbg_rf_wd : xlen_t;
  signal dbg_flags : flags_t;
  signal dbg_moves : std_logic_vector(NUM_BUSES-1 downto 0);

  signal dmem0_reg : std_logic_vector(31 downto 0) := (others => '0');
  signal cyc_cnt   : unsigned(31 downto 0) := (others => '0');
  signal pass_flag : std_logic := '0';

  -- UART TX state machine
  type tx_state_t is (TX_WAIT_HALT, TX_LOAD, TX_SEND, TX_PAUSE);
  signal tx_state  : tx_state_t := TX_WAIT_HALT;
  signal tx_idx    : natural range 0 to MSG_LEN-1 := 0;
  signal tx_shift  : std_logic_vector(9 downto 0) := (others => '1');
  signal tx_bit    : natural range 0 to 9 := 0;
  signal tx_bdiv   : natural range 0 to BAUD_DIV-1 := 0;
  signal tx_wait_cnt : natural range 0 to REP_CYC := 0;
  signal tx_out    : std_logic := '1';

  function hex_ascii(nib : std_logic_vector(3 downto 0)) return std_logic_vector is
    variable v : unsigned(3 downto 0);
  begin
    v := unsigned(nib);
    if v < 10 then
      return std_logic_vector(to_unsigned(48 + to_integer(v), 8)); -- '0'..'9'
    else
      return std_logic_vector(to_unsigned(55 + to_integer(v), 8)); -- 'A'..'F'
    end if;
  end function;

  function msg_byte(
    idx : natural;
    sum : std_logic_vector(31 downto 0);
    cyc : std_logic_vector(31 downto 0)
  ) return std_logic_vector is
  begin
    case idx is
      when 0  => return x"53"; -- 'S'
      when 1  => return x"55"; -- 'U'
      when 2  => return x"4D"; -- 'M'
      when 3  => return x"3D"; -- '='
      when 4  => return hex_ascii(sum(31 downto 28));
      when 5  => return hex_ascii(sum(27 downto 24));
      when 6  => return hex_ascii(sum(23 downto 20));
      when 7  => return hex_ascii(sum(19 downto 16));
      when 8  => return hex_ascii(sum(15 downto 12));
      when 9  => return hex_ascii(sum(11 downto 8));
      when 10 => return hex_ascii(sum(7 downto 4));
      when 11 => return hex_ascii(sum(3 downto 0));
      when 12 => return x"20"; -- ' '
      when 13 => return x"43"; -- 'C'
      when 14 => return x"59"; -- 'Y'
      when 15 => return x"43"; -- 'C'
      when 16 => return x"3D"; -- '='
      when 17 => return hex_ascii(cyc(31 downto 28));
      when 18 => return hex_ascii(cyc(27 downto 24));
      when 19 => return hex_ascii(cyc(23 downto 20));
      when 20 => return hex_ascii(cyc(19 downto 16));
      when 21 => return hex_ascii(cyc(15 downto 12));
      when 22 => return hex_ascii(cyc(11 downto 8));
      when 23 => return hex_ascii(cyc(7 downto 4));
      when 24 => return hex_ascii(cyc(3 downto 0));
      when 25 => return x"0D"; -- '\r'
      when others => return x"0A"; -- '\n'
    end case;
  end function;
begin

  -- Clean behavioral divide-by-2: 100 MHz -> 50 MHz
  process (clk_i)
  begin
    if rising_edge(clk_i) then
      div_clk <= not div_clk;
    end if;
  end process;

  -- Synchronize active-low reset into div_clk domain
  process (div_clk)
  begin
    if rising_edge(div_clk) then
      rst_sync <= rst_sync(0) & (not rst_ni);
    end if;
  end process;
  rst <= rst_sync(1);

  u_top : entity work.mahoraga_top_min
    generic map (
      INT_IMEM_EN      => true,
      INT_DMEM_EN      => true,
      IMEM_ADDR_W      => IMEM_ADDR_W,
      DMEM_ADDR_W      => DMEM_ADDR_W,
      IMEM_INIT_FILE   => IMEM_INIT_FILE,
      DMEM_INIT_FILE   => DMEM_INIT_FILE,
      G_FU_DIV_EN      => G_FU_DIV_EN,
      G_RF_INDIRECT_EN => G_RF_INDIRECT_EN,
      G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
      G_ALU_LATENCY    => G_ALU_LATENCY,
      G_PRIV_EN        => G_PRIV_EN,
      G_MMU_EN         => G_MMU_EN,
      G_TLB_ENTRIES    => G_TLB_ENTRIES,
      G_ATOMIC_EN      => G_ATOMIC_EN,
      G_BP_EN          => G_BP_EN,
      G_BTB_ENTRIES    => G_BTB_ENTRIES
    )
    port map (
      clk_i       => div_clk,
      rst_i       => rst,
      imem_req_o  => imem_req,
      dmem_req_o  => dmem_req,
      halted_o    => halted,
      dbg_val_o   => dbg_val,
      dbg_pc_o    => dbg_pc,
      dbg_rf_we_o => dbg_rf_we,
      dbg_rf_wa_o => dbg_rf_wa,
      dbg_rf_wd_o => dbg_rf_wd,
      dbg_flags_o => dbg_flags,
      dbg_moves_o => dbg_moves
    );

  -- Capture dmem[0] checksum and total execution cycles
  process (div_clk)
  begin
    if rising_edge(div_clk) then
      if rst = '1' then
        dmem0_reg <= (others => '0');
        cyc_cnt   <= (others => '0');
      else
        if halted = '0' then
          cyc_cnt <= cyc_cnt + 1;
        end if;
        if dmem_req(0).en = '1' and dmem_req(0).we = '1' and
           unsigned(dmem_req(0).addr(DMEM_ADDR_W+1 downto 2)) = 0 then
          for b in 0 to 3 loop
            if dmem_req(0).wstrb(b) = '1' then
              dmem0_reg(8*b+7 downto 8*b) <= dmem_req(0).wdata(8*b+7 downto 8*b);
            end if;
          end loop;
        end if;
        if N_LSU > 1 then
          if dmem_req(N_LSU-1).en = '1' and dmem_req(N_LSU-1).we = '1' and
             unsigned(dmem_req(N_LSU-1).addr(DMEM_ADDR_W+1 downto 2)) = 0 then
            for b in 0 to 3 loop
              if dmem_req(N_LSU-1).wstrb(b) = '1' and
                 not (dmem_req(0).en = '1' and dmem_req(0).we = '1' and
                      unsigned(dmem_req(0).addr(DMEM_ADDR_W+1 downto 2)) = 0 and
                      dmem_req(0).wstrb(b) = '1') then
                dmem0_reg(8*b+7 downto 8*b) <= dmem_req(N_LSU-1).wdata(8*b+7 downto 8*b);
              end if;
            end loop;
          end if;
        end if;
      end if;
    end if;
  end process;

  pass_flag <= '1' when (halted = '1' and dmem0_reg = G_EXPECTED_SUM) else '0';
  led_o     <= halted & pass_flag & dmem0_reg(13 downto 0);

  -- 115200-8N1 UART TX reporting "SUM=XXXXXXXX CYC=YYYYYYYY\r\n" on halt (repeating ~1 Hz)
  process (div_clk)
    variable bval : std_logic_vector(7 downto 0);
  begin
    if rising_edge(div_clk) then
      if rst = '1' then
        tx_state <= TX_WAIT_HALT;
        tx_idx   <= 0;
        tx_bit   <= 0;
        tx_bdiv  <= 0;
        tx_wait_cnt <= 0;
        tx_out   <= '1';
      else
        case tx_state is
          when TX_WAIT_HALT =>
            tx_out <= '1';
            if halted = '1' then
              tx_idx   <= 0;
              tx_state <= TX_LOAD;
            end if;

          when TX_LOAD =>
            bval     := msg_byte(tx_idx, dmem0_reg, std_logic_vector(cyc_cnt));
            tx_shift <= '1' & bval & '0'; -- stop + data[7:0] + start
            tx_bit   <= 0;
            tx_bdiv  <= 0;
            tx_state <= TX_SEND;

          when TX_SEND =>
            tx_out <= tx_shift(tx_bit);
            if tx_bdiv = BAUD_DIV - 1 then
              tx_bdiv <= 0;
              if tx_bit = 9 then
                if tx_idx = MSG_LEN - 1 then
                  tx_wait_cnt <= 0;
                  tx_state <= TX_PAUSE;
                else
                  tx_idx   <= tx_idx + 1;
                  tx_state <= TX_LOAD;
                end if;
              else
                tx_bit <= tx_bit + 1;
              end if;
            else
              tx_bdiv <= tx_bdiv + 1;
            end if;

          when TX_PAUSE =>
            tx_out <= '1';
            if tx_wait_cnt = REP_CYC - 1 then
              tx_idx   <= 0;
              tx_state <= TX_LOAD;
            else
              tx_wait_cnt <= tx_wait_cnt + 1;
            end if;
        end case;
      end if;
    end if;
  end process;

  uart_tx_o <= tx_out;

end architecture rtl;
