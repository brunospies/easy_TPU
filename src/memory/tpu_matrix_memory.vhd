
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_matrix_memory.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-11
--
-- Description :
--   Parameterizable simple dual-port synchronous memory for matrix
--   storage. Supports independent read and write enables and
--   configurable FPGA memory resource inference.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_matrix_memory is
    generic (
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;
        DEPTH      : positive := DEFAULT_M * DEFAULT_N;
        MEM_STYLE : string := DEFAULT_MEM_STYLE
    );
    port (
        clk_i     : in  std_logic;

        -- Write port
        wr_en_i   : in  std_logic;
        wr_addr_i : in  unsigned(addr_width(DEPTH) - 1 downto 0);
        wr_data_i : in  std_logic_vector(DATA_WIDTH - 1 downto 0);

        -- Read port
        rd_en_i   : in  std_logic;
        rd_addr_i : in  unsigned(addr_width(DEPTH) - 1 downto 0);
        rd_data_o : out std_logic_vector(DATA_WIDTH - 1 downto 0)
    );
end entity tpu_matrix_memory;


architecture rtl of tpu_matrix_memory is

    ------------------------------------------------------------------------
    -- Memory type
    ------------------------------------------------------------------------

    type memory_t is array (0 to DEPTH - 1) of
        std_logic_vector(DATA_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal memory : memory_t;

    signal rd_data_reg :
        std_logic_vector(DATA_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Synthesis attributes
    ------------------------------------------------------------------------

    attribute ram_style : string;

    attribute ram_style of memory : signal is MEM_STYLE;

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert MEM_STYLE = "auto" or
           MEM_STYLE = "block" or
           MEM_STYLE = "distributed" or
           MEM_STYLE = "registers"
        report "Invalid MEM_STYLE configuration"
        severity failure;

    ------------------------------------------------------------------------
    -- Simulation address validation
    ------------------------------------------------------------------------

    -- synthesis translate_off

    validation_proc : process(clk_i)
    begin
        if rising_edge(clk_i) then

            if wr_en_i = '1' then

                assert to_integer(wr_addr_i) < DEPTH
                    report "Memory write address out of range"
                    severity failure;

            end if;

            if rd_en_i = '1' then

                assert to_integer(rd_addr_i) < DEPTH
                    report "Memory read address out of range"
                    severity failure;

            end if;

        end if;
    end process validation_proc;

    -- synthesis translate_on

    ------------------------------------------------------------------------
    -- Memory read and write process
    --
    -- Synchronous write
    -- Synchronous read
    -- Read-first behavior for same-address access
    ------------------------------------------------------------------------

    memory_proc : process(clk_i)
    begin
        if rising_edge(clk_i) then

            if wr_en_i = '1' then

                memory(to_integer(wr_addr_i)) <= wr_data_i;

            end if;

            if rd_en_i = '1' then

                rd_data_reg <= memory(to_integer(rd_addr_i));

            end if;

        end if;
    end process memory_proc;

    ------------------------------------------------------------------------
    -- Output assignment
    ------------------------------------------------------------------------

    rd_data_o <= rd_data_reg;

end architecture rtl;
