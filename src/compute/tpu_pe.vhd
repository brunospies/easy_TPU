
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_pe.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable processing element composed of parallel signed
--   multiply-accumulate units. Supports individual lane enabling
--   and combinational reduction of partial accumulation results.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_pe is
    generic (
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

        ACC_WIDTH  : positive := accumulator_width(
            DATA_WIDTH, DEFAULT_N
        );

        NUM_MACS   : positive :=
            DEFAULT_DSP_COUNT / DEFAULT_PARALLELISM
    );
    port (
        clk_i   : in std_logic;
        rst_i   : in std_logic;
        en_i    : in std_logic;
        clear_i : in std_logic;

        -- Individual MAC lane enables
        lane_en_i : in std_logic_vector(
            NUM_MACS - 1 downto 0
        );

        -- Packed input operands
        a_i : in std_logic_vector(
            NUM_MACS * DATA_WIDTH - 1 downto 0
        );

        b_i : in std_logic_vector(
            NUM_MACS * DATA_WIDTH - 1 downto 0
        );

        -- Reduced accumulation result
        result_o : out signed(ACC_WIDTH - 1 downto 0)
    );
end entity tpu_pe;


architecture rtl of tpu_pe is

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    type accumulator_array_t is array (
        0 to NUM_MACS - 1
    ) of signed(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal mac_acc : accumulator_array_t;

    signal mac_en : std_logic_vector(
        NUM_MACS - 1 downto 0
    );

    signal result_sum : signed(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Synthesis attributes
    ------------------------------------------------------------------------

    attribute use_dsp : string;

    attribute use_dsp of result_sum : signal is "no";

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert ACC_WIDTH >= 2 * DATA_WIDTH
        report "PE accumulator width is too small"
        severity failure;

    ------------------------------------------------------------------------
    -- Parallel MAC generation
    ------------------------------------------------------------------------

    gen_macs : for i in 0 to NUM_MACS - 1 generate

        --------------------------------------------------------------------
        -- Lane enable
        --------------------------------------------------------------------

        mac_en(i) <= en_i and lane_en_i(i);

        --------------------------------------------------------------------
        -- MAC instance
        --------------------------------------------------------------------

        mac_inst : entity work.tpu_mac
            generic map (
                DATA_WIDTH => DATA_WIDTH,
                ACC_WIDTH  => ACC_WIDTH
            )
            port map (
                clk_i   => clk_i,
                rst_i   => rst_i,
                en_i    => mac_en(i),
                clear_i => clear_i,

                a_i => signed(
                    a_i(
                        (i + 1) * DATA_WIDTH - 1
                        downto i * DATA_WIDTH
                    )
                ),

                b_i => signed(
                    b_i(
                        (i + 1) * DATA_WIDTH - 1
                        downto i * DATA_WIDTH
                    )
                ),

                acc_o => mac_acc(i)
            );

    end generate gen_macs;

    ------------------------------------------------------------------------
    -- Combinational reduction
    --
    -- Sum all partial MAC accumulators.
    -- The accumulator width must cover the complete dot product.
    ------------------------------------------------------------------------

    reduction_proc : process(mac_acc)

        variable sum_value :
            signed(ACC_WIDTH - 1 downto 0);

    begin

        sum_value := (others => '0');

        for i in 0 to NUM_MACS - 1 loop

            sum_value := sum_value + mac_acc(i);

        end loop;

        result_sum <= sum_value;

    end process reduction_proc;

    ------------------------------------------------------------------------
    -- Output assignment
    ------------------------------------------------------------------------

    result_o <= result_sum;

end architecture rtl;
