--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_mac.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-10
--
-- Description :
--   Parameterizable signed multiply-accumulate unit designed for
--   efficient DSP48E1 inference on Xilinx Artix-7 FPGAs.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_mac is
    generic (
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;
        ACC_WIDTH  : positive := accumulator_width(DATA_WIDTH, DEFAULT_N)
    );
    port (
        clk_i   : in  std_logic;
        rst_i   : in  std_logic;
        en_i    : in  std_logic;
        clear_i : in  std_logic;

        a_i     : in  signed(DATA_WIDTH - 1 downto 0);
        b_i     : in  signed(DATA_WIDTH - 1 downto 0);

        acc_o   : out signed(ACC_WIDTH - 1 downto 0)
    );
end entity tpu_mac;


architecture rtl of tpu_mac is

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal acc_reg : signed(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Synthesis attributes
    ------------------------------------------------------------------------

    attribute use_dsp : string;
    attribute use_dsp of acc_reg : signal is "yes";

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert ACC_WIDTH >= 2 * DATA_WIDTH
        report "ACC_WIDTH is too small for the multiplication result"
        severity failure;

    ------------------------------------------------------------------------
    -- Multiply-accumulate process
    ------------------------------------------------------------------------

    mac_proc : process(clk_i)
    begin
        if rising_edge(clk_i) then
            if rst_i = '1' then

                acc_reg <= (others => '0');

            elsif clear_i = '1' then

                acc_reg <= (others => '0');

            elsif en_i = '1' then

                acc_reg <= acc_reg + resize(a_i * b_i, ACC_WIDTH);

            end if;
        end if;
    end process mac_proc;

    ------------------------------------------------------------------------
    -- Output assignment
    ------------------------------------------------------------------------

    acc_o <= acc_reg;

end architecture rtl;
