
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_compute_array.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable parallel compute array composed of processing
--   elements. Distributes the available MAC units across independent
--   processing groups and provides individual PE and lane control.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_compute_array is
    generic (
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

        ACC_WIDTH  : positive := accumulator_width(
            DATA_WIDTH, DEFAULT_N
        );

        DSP_COUNT   : positive := DEFAULT_DSP_COUNT;
        PARALLELISM : positive := DEFAULT_PARALLELISM
    );
    port (
        clk_i   : in std_logic;
        rst_i   : in std_logic;

        -- Global compute enable
        en_i    : in std_logic;

        -- Individual PE control
        pe_en_i : in std_logic_vector(
            PARALLELISM - 1 downto 0
        );

        pe_clear_i : in std_logic_vector(
            PARALLELISM - 1 downto 0
        );

        -- Individual MAC lane enables
        lane_en_i : in std_logic_vector(
            DSP_COUNT - 1 downto 0
        );

        -- Packed input operands
        a_i : in std_logic_vector(
            DSP_COUNT * DATA_WIDTH - 1 downto 0
        );

        b_i : in std_logic_vector(
            DSP_COUNT * DATA_WIDTH - 1 downto 0
        );

        -- Packed PE results
        result_o : out std_logic_vector(
            PARALLELISM * ACC_WIDTH - 1 downto 0
        )
    );
end entity tpu_compute_array;


architecture rtl of tpu_compute_array is

    ------------------------------------------------------------------------
    -- Architecture configuration
    ------------------------------------------------------------------------

    constant NUM_PES : positive := PARALLELISM;

    constant MACS_PER_PE : natural :=
        DSP_COUNT / PARALLELISM;

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    type pe_result_array_t is array (
        0 to NUM_PES - 1
    ) of signed(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal pe_result : pe_result_array_t;

    signal pe_en : std_logic_vector(
        NUM_PES - 1 downto 0
    );

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert DSP_COUNT >= PARALLELISM
        report "DSP_COUNT must be greater than or equal to PARALLELISM"
        severity failure;

    assert DSP_COUNT mod PARALLELISM = 0
        report "DSP_COUNT must be divisible by PARALLELISM"
        severity failure;

    assert ACC_WIDTH >= 2 * DATA_WIDTH
        report "Compute array accumulator width is too small"
        severity failure;

    ------------------------------------------------------------------------
    -- Processing element generation
    --
    -- Generate PEs only for valid hardware configurations.
    ------------------------------------------------------------------------

    gen_valid_config : if
        DSP_COUNT >= PARALLELISM and
        DSP_COUNT mod PARALLELISM = 0
    generate

        gen_pes : for i in 0 to NUM_PES - 1 generate

            ----------------------------------------------------------------
            -- Local configuration
            ----------------------------------------------------------------

            constant LANE_LOW : natural := i * MACS_PER_PE;

            constant LANE_HIGH : natural := (i + 1) * MACS_PER_PE - 1;

            constant DATA_LOW : natural := i * MACS_PER_PE * DATA_WIDTH;

            constant DATA_HIGH : natural := (i + 1) * MACS_PER_PE * DATA_WIDTH - 1;

            constant RESULT_LOW : natural := i * ACC_WIDTH;

            constant RESULT_HIGH : natural := (i + 1) * ACC_WIDTH - 1;

        begin

            ----------------------------------------------------------------
            -- Individual PE enable
            ----------------------------------------------------------------

            pe_en(i) <= en_i and pe_en_i(i);

            ----------------------------------------------------------------
            -- Processing element instance
            ----------------------------------------------------------------

            pe_inst : entity work.tpu_pe
                generic map (
                    DATA_WIDTH => DATA_WIDTH,
                    ACC_WIDTH  => ACC_WIDTH,
                    NUM_MACS   => MACS_PER_PE
                )
                port map (
                    clk_i   => clk_i,
                    rst_i   => rst_i,
                    en_i    => pe_en(i),
                    clear_i => pe_clear_i(i),

                    lane_en_i => lane_en_i(LANE_HIGH downto LANE_LOW),

                    a_i => a_i(DATA_HIGH downto DATA_LOW),

                    b_i => b_i(DATA_HIGH downto DATA_LOW),

                    result_o => pe_result(i)
                );

            ----------------------------------------------------------------
            -- Pack individual PE results into the output bus
            ----------------------------------------------------------------

            result_o(RESULT_HIGH downto RESULT_LOW) <= std_logic_vector(pe_result(i));

        end generate gen_pes;

    end generate gen_valid_config;

end architecture rtl;
