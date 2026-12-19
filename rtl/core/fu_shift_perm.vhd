-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.4 - Registered Shifter, BEXT/BINS, 2-Stage Chunked PEXT & Permute
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_shift_perm is
  port (
    clk_i     : in  std_logic;
    rst_i     : in  std_logic;
    stall_i   : in  std_logic := '0';
    a_we_i    : in  std_logic;
    a_data_i  : in  xlen_t;
    c_we_i    : in  std_logic;
    c_data_i  : in  xlen_t;
    trig_we_i : in  std_logic;
    trig_op_i : in  std_logic_vector(3 downto 0);
    trig_b_i  : in  xlen_t;
    lane_i    : in  lane_mode_t;
    res_o     : out xlen_t
  );
end entity fu_shift_perm;

architecture rtl of fu_shift_perm is
  constant N_BYTES : natural := XLEN / 8;

  type byte_arr_t is array (0 to N_BYTES-1) of std_logic_vector(7 downto 0);
  type cnt_arr_t  is array (0 to N_BYTES-1) of unsigned(3 downto 0);

  signal op_a_reg : xlen_t := (others => '0');
  signal op_b_reg : xlen_t := (others => '0');
  signal op_c_reg : xlen_t := (others => '0');
  signal opc_reg  : std_logic_vector(3 downto 0) := (others => '0');
  signal lane_reg : lane_mode_t := LANE_1X;
  signal trig_reg : std_logic := '0';
  signal res_reg  : xlen_t := (others => '0');

  -- 2-stage chunked PEXT pipeline registers (breaks 32-bit carry/mux chain)
  signal pext_pend_reg : std_logic := '0';
  signal pext_byte_reg : byte_arr_t := (others => (others => '0'));
  signal pext_cnt_reg  : cnt_arr_t  := (others => (others => '0'));
begin

  res_o <= res_reg;

  process (clk_i)
    variable v_res   : xlen_t;
    variable v_shamt : natural;
    variable v_off   : natural;
    variable v_wid   : natural;
    variable v_k     : natural;
    variable v_cnt   : natural;
    variable v_found : boolean;
    variable v_sel   : natural;
    variable v_b_res : std_logic_vector(7 downto 0);
    variable v_b_cnt : natural range 0 to 8;
    variable v_pref  : natural range 0 to XLEN;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg      <= (others => '0');
        op_b_reg      <= (others => '0');
        op_c_reg      <= (others => '0');
        opc_reg       <= (others => '0');
        lane_reg      <= LANE_1X;
        trig_reg      <= '0';
        res_reg       <= (others => '0');
        pext_pend_reg <= '0';
        pext_byte_reg <= (others => (others => '0'));
        pext_cnt_reg  <= (others => (others => '0'));
      elsif stall_i = '0' then
        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;
        if c_we_i = '1' then
          op_c_reg <= c_data_i;
        end if;
        trig_reg <= trig_we_i;
        if trig_we_i = '1' then
          op_b_reg <= trig_b_i;
          opc_reg  <= trig_op_i;
          lane_reg <= lane_i;
        end if;

        pext_pend_reg <= '0';

        -- Stage B of 2-stage PEXT: prefix-shift & OR pre-compacted 8-bit chunks
        if pext_pend_reg = '1' then
          v_res  := (others => '0');
          v_pref := 0;
          for b in 0 to N_BYTES-1 loop
            v_res := v_res or std_logic_vector(
              shift_left(resize(unsigned(pext_byte_reg(b)), XLEN), v_pref)
            );
            v_pref := v_pref + to_integer(pext_cnt_reg(b));
          end loop;
          res_reg <= v_res;
        end if;

        if trig_reg = '1' then
          v_res   := (others => '0');
          v_shamt := to_integer(unsigned(op_b_reg(5 downto 0))) mod XLEN;

          case opc_reg is
            when SHF_OP_SLL =>
              if lane_reg = LANE_2X then
                v_shamt := to_integer(unsigned(op_b_reg(3 downto 0)));
                for i in 0 to 1 loop
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := std_logic_vector(
                    shift_left(unsigned(op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2))), v_shamt)
                  );
                end loop;
              elsif lane_reg = LANE_4X then
                v_shamt := to_integer(unsigned(op_b_reg(2 downto 0)));
                for i in 0 to 3 loop
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := std_logic_vector(
                    shift_left(unsigned(op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4))), v_shamt)
                  );
                end loop;
              else
                v_res := std_logic_vector(shift_left(unsigned(op_a_reg), v_shamt));
              end if;
              res_reg <= v_res;

            when SHF_OP_SRL =>
              if lane_reg = LANE_2X then
                v_shamt := to_integer(unsigned(op_b_reg(3 downto 0)));
                for i in 0 to 1 loop
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := std_logic_vector(
                    shift_right(unsigned(op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2))), v_shamt)
                  );
                end loop;
              elsif lane_reg = LANE_4X then
                v_shamt := to_integer(unsigned(op_b_reg(2 downto 0)));
                for i in 0 to 3 loop
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := std_logic_vector(
                    shift_right(unsigned(op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4))), v_shamt)
                  );
                end loop;
              else
                v_res := std_logic_vector(shift_right(unsigned(op_a_reg), v_shamt));
              end if;
              res_reg <= v_res;

            when SHF_OP_SRA =>
              if lane_reg = LANE_2X then
                v_shamt := to_integer(unsigned(op_b_reg(3 downto 0)));
                for i in 0 to 1 loop
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := std_logic_vector(
                    shift_right(signed(op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2))), v_shamt)
                  );
                end loop;
              elsif lane_reg = LANE_4X then
                v_shamt := to_integer(unsigned(op_b_reg(2 downto 0)));
                for i in 0 to 3 loop
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := std_logic_vector(
                    shift_right(signed(op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4))), v_shamt)
                  );
                end loop;
              else
                v_res := std_logic_vector(shift_right(signed(op_a_reg), v_shamt));
              end if;
              res_reg <= v_res;

            when SHF_OP_ROL =>
              res_reg <= std_logic_vector(rotate_left(unsigned(op_a_reg), v_shamt));

            when SHF_OP_ROR =>
              res_reg <= std_logic_vector(rotate_right(unsigned(op_a_reg), v_shamt));

            when SHF_OP_BEXT =>
              v_off := to_integer(unsigned(op_b_reg(5 downto 0))) mod XLEN;
              v_wid := to_integer(unsigned(op_b_reg(11 downto 6)));
              for i in 0 to XLEN-1 loop
                if i < v_wid and (v_off + i) < XLEN then
                  v_res(i) := op_a_reg(v_off + i);
                end if;
              end loop;
              res_reg <= v_res;

            when SHF_OP_BINS =>
              v_res := op_a_reg;
              v_off := to_integer(unsigned(op_b_reg(5 downto 0))) mod XLEN;
              v_wid := to_integer(unsigned(op_b_reg(11 downto 6)));
              for i in 0 to XLEN-1 loop
                if i < v_wid and (v_off + i) < XLEN then
                  v_res(v_off + i) := op_c_reg(i);
                end if;
              end loop;
              res_reg <= v_res;

            when SHF_OP_PEXT =>
              -- Stage A: Independent 8-bit chunk PEXT + 4-bit popcount
              for b in 0 to N_BYTES-1 loop
                v_b_res := (others => '0');
                v_b_cnt := 0;
                for i in 0 to 7 loop
                  if op_b_reg(b*8 + i) = '1' then
                    v_b_res(v_b_cnt) := op_a_reg(b*8 + i);
                    v_b_cnt := v_b_cnt + 1;
                  end if;
                end loop;
                pext_byte_reg(b) <= v_b_res;
                pext_cnt_reg(b)  <= to_unsigned(v_b_cnt, 4);
              end loop;
              pext_pend_reg <= '1';

            when SHF_OP_BSWAP =>
              for i in 0 to N_BYTES-1 loop
                v_res((i+1)*8-1 downto i*8) := op_a_reg((N_BYTES-i)*8-1 downto (N_BYTES-1-i)*8);
              end loop;
              res_reg <= v_res;

            when SHF_OP_SHUFFLE =>
              for i in 0 to N_BYTES-1 loop
                v_sel := to_integer(unsigned(op_b_reg(i*2+1 downto i*2))) mod N_BYTES;
                v_res((i+1)*8-1 downto i*8) := op_a_reg((v_sel+1)*8-1 downto v_sel*8);
              end loop;
              res_reg <= v_res;

            when SHF_OP_ZIP =>
              for i in 0 to (XLEN/16)-1 loop
                v_res((2*i+1)*8-1 downto (2*i)*8)   := op_a_reg((i+1)*8-1 downto i*8);
                v_res((2*i+2)*8-1 downto (2*i+1)*8) := op_b_reg((i+1)*8-1 downto i*8);
              end loop;
              res_reg <= v_res;

            when SHF_OP_UNZIP =>
              for i in 0 to (XLEN/16)-1 loop
                v_res((i+1)*8-1 downto i*8)                  := op_a_reg((2*i+1)*8-1 downto (2*i)*8);
                v_res((i+1+XLEN/16)*8-1 downto (i+XLEN/16)*8) := op_b_reg((2*i+1)*8-1 downto (2*i)*8);
              end loop;
              res_reg <= v_res;

            when SHF_OP_POPCNT =>
              v_cnt := 0;
              for i in 0 to XLEN-1 loop
                if op_a_reg(i) = '1' then
                  v_cnt := v_cnt + 1;
                end if;
              end loop;
              res_reg <= std_logic_vector(to_unsigned(v_cnt, XLEN));

            when SHF_OP_CLZ =>
              v_cnt   := 0;
              v_found := false;
              for i in XLEN-1 downto 0 loop
                if not v_found then
                  if op_a_reg(i) = '1' then
                    v_found := true;
                  else
                    v_cnt := v_cnt + 1;
                  end if;
                end if;
              end loop;
              res_reg <= std_logic_vector(to_unsigned(v_cnt, XLEN));

            when SHF_OP_FIRST_MATCH =>
              v_res   := (others => '1');
              v_found := false;
              for i in 0 to N_BYTES-1 loop
                if not v_found and unsigned(op_a_reg((i+1)*8-1 downto i*8)) /= 0 then
                  v_res   := std_logic_vector(to_unsigned(i, XLEN));
                  v_found := true;
                end if;
              end loop;
              res_reg <= v_res;

            when others =>
              res_reg <= (others => '0');
          end case;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
