-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.8 - Minimal Vendor-Independent PLIC (External Interrupt Controller)
-- Supports priority, pending, enable, threshold, and claim/complete registers.
-- Register offsets (standard RISC-V PLIC-compatible subset):
--   0x000000 + 4*src : Source priority (3-bit, src = 1..G_NUM_SOURCES)
--   0x001000         : Pending bitmask (RO)
--   0x002000         : Enable bitmask (RW)
--   0x200000         : Priority threshold (RW)
--   0x200004         : Claim (read) / Complete (write)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity plic is
  generic (
    G_NUM_SOURCES : natural := 4
  );
  port (
    clk_i     : in  std_logic;
    rst_i     : in  std_logic;
    -- Interrupt source inputs (bit 0 = source 1, bit 1 = source 2, ...)
    src_irq_i : in  std_logic_vector(G_NUM_SOURCES - 1 downto 0);
    -- Simple MMIO interface (byte offset within PLIC window)
    req_en_i  : in  std_logic;
    req_we_i  : in  std_logic;
    addr_i    : in  std_logic_vector(23 downto 0);
    wdata_i   : in  std_logic_vector(31 downto 0);
    rdata_o   : out std_logic_vector(31 downto 0);
    -- External IRQ output to core
    irq_ext_o : out std_logic
  );
end entity plic;

architecture rtl of plic is
  type prio_arr_t is array (1 to G_NUM_SOURCES) of unsigned(2 downto 0);

  signal prio_reg    : prio_arr_t := (others => (others => '0'));
  signal pending_reg : std_logic_vector(G_NUM_SOURCES downto 0) := (others => '0');
  signal enable_reg  : std_logic_vector(G_NUM_SOURCES downto 0) := (others => '0');
  signal claimed_reg : std_logic_vector(G_NUM_SOURCES downto 0) := (others => '0');
  signal thresh_reg  : unsigned(2 downto 0) := (others => '0');
  signal best_id_c   : natural range 0 to G_NUM_SOURCES := 0;
  signal rdata_reg   : std_logic_vector(31 downto 0) := (others => '0');
begin

  rdata_o <= rdata_reg;

  p_arb : process (pending_reg, enable_reg, claimed_reg, prio_reg, thresh_reg)
    variable v_best_id   : natural range 0 to G_NUM_SOURCES := 0;
    variable v_best_prio : unsigned(2 downto 0) := (others => '0');
  begin
    v_best_id   := 0;
    v_best_prio := thresh_reg;
    for s in 1 to G_NUM_SOURCES loop
      if pending_reg(s) = '1' and enable_reg(s) = '1' and claimed_reg(s) = '0' then
        if prio_reg(s) > v_best_prio then
          v_best_prio := prio_reg(s);
          v_best_id   := s;
        end if;
      end if;
    end loop;
    best_id_c <= v_best_id;
    irq_ext_o <= '1' when v_best_id /= 0 else '0';
  end process p_arb;

  p_seq : process (clk_i)
    variable v_off : natural;
    variable v_src : natural;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        prio_reg    <= (others => (others => '0'));
        pending_reg <= (others => '0');
        enable_reg  <= (others => '0');
        claimed_reg <= (others => '0');
        thresh_reg  <= (others => '0');
        rdata_reg   <= (others => '0');
      else
        -- Latch incoming active interrupt sources
        for s in 1 to G_NUM_SOURCES loop
          if src_irq_i(s - 1) = '1' and claimed_reg(s) = '0' then
            pending_reg(s) <= '1';
          end if;
        end loop;

        if req_en_i = '1' then
          v_off := to_integer(unsigned(addr_i(21 downto 0)));
          if req_we_i = '1' then
            if v_off >= 4 and v_off <= (G_NUM_SOURCES * 4) then
              v_src := v_off / 4;
              prio_reg(v_src) <= unsigned(wdata_i(2 downto 0));
            elsif v_off = 16#002000# then
              enable_reg <= wdata_i(G_NUM_SOURCES downto 0);
            elsif v_off = 16#200000# then
              thresh_reg <= unsigned(wdata_i(2 downto 0));
            elsif v_off = 16#200004# then
              -- Complete: release claimed source
              v_src := to_integer(unsigned(wdata_i(7 downto 0)));
              if v_src >= 1 and v_src <= G_NUM_SOURCES then
                claimed_reg(v_src) <= '0';
                if src_irq_i(v_src - 1) = '1' then
                  pending_reg(v_src) <= '1';
                end if;
              end if;
            end if;
          else
            rdata_reg <= (others => '0');
            if v_off >= 4 and v_off <= (G_NUM_SOURCES * 4) then
              v_src := v_off / 4;
              rdata_reg(2 downto 0) <= std_logic_vector(prio_reg(v_src));
            elsif v_off = 16#001000# then
              rdata_reg(G_NUM_SOURCES downto 0) <= pending_reg;
            elsif v_off = 16#002000# then
              rdata_reg(G_NUM_SOURCES downto 0) <= enable_reg;
            elsif v_off = 16#200000# then
              rdata_reg(2 downto 0) <= std_logic_vector(thresh_reg);
            elsif v_off = 16#200004# then
              -- Claim: return highest-priority source & mark claimed
              rdata_reg <= std_logic_vector(to_unsigned(best_id_c, 32));
              if best_id_c /= 0 then
                pending_reg(best_id_c) <= '0';
                claimed_reg(best_id_c) <= '1';
              end if;
            end if;
          end if;
        end if;
      end if;
    end if;
  end process p_seq;

end architecture rtl;
