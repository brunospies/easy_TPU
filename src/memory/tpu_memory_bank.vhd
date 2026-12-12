
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_memory_bank.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable interleaved memory banking module.
--   Provides a single logical write interface and independent
--   synchronous read ports for multiple memory banks.
--   Supports configurable FPGA memory resource inference.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_memory_bank is
    generic (
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;
        DEPTH      : positive := DEFAULT_M * DEFAULT_N;
        NUM_BANKS  : positive := DEFAULT_DSP_COUNT;
        MEM_STYLE  : string   := DEFAULT_MEM_STYLE
    );
    port (
        clk_i : in std_logic;

        -- Logical write interface
        wr_en_i : in std_logic;

        wr_addr_i : in unsigned(
            addr_width(DEPTH) - 1 downto 0
        );

        wr_data_i : in std_logic_vector(
            DATA_WIDTH - 1 downto 0
        );

        -- Individual bank read enables
        rd_en_i : in std_logic_vector(
            NUM_BANKS - 1 downto 0
        );

        -- Packed local read addresses
        rd_addr_i : in std_logic_vector(
            NUM_BANKS * addr_width(
                ceil_div(DEPTH, NUM_BANKS)
            ) - 1 downto 0
        );

        -- Packed bank read data
        rd_data_o : out std_logic_vector(
            NUM_BANKS * DATA_WIDTH - 1 downto 0
        )
    );
end entity tpu_memory_bank;


architecture rtl of tpu_memory_bank is

    ------------------------------------------------------------------------
    -- Memory bank configuration
    ------------------------------------------------------------------------

    constant BANK_DEPTH : positive :=
        ceil_div(DEPTH, NUM_BANKS);

    constant BANK_ADDR_WIDTH : positive :=
        addr_width(BANK_DEPTH);

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    subtype bank_address_t is
        unsigned(BANK_ADDR_WIDTH - 1 downto 0);

    subtype bank_data_t is
        std_logic_vector(DATA_WIDTH - 1 downto 0);

    type bank_data_array_t is array (
        0 to NUM_BANKS - 1
    ) of bank_data_t;

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal bank_wr_en : std_logic_vector(
        NUM_BANKS - 1 downto 0
    );

    signal bank_wr_addr : bank_address_t;

    signal bank_rd_data : bank_data_array_t;

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert MEM_STYLE = "auto" or
           MEM_STYLE = "block" or
           MEM_STYLE = "distributed" or
           MEM_STYLE = "registers"
        report "Invalid memory bank MEM_STYLE configuration"
        severity failure;

    ------------------------------------------------------------------------
    -- Logical write address decoder
    --
    -- Bank index    = logical address mod NUM_BANKS
    -- Local address = logical address / NUM_BANKS
    ------------------------------------------------------------------------

    write_decoder_proc : process(wr_en_i, wr_addr_i)

        variable logical_addr : natural;
        variable bank_index   : natural;
        variable local_addr   : natural;

    begin

        -- Default assignments prevent latch inference.

        bank_wr_en   <= (others => '0');
        bank_wr_addr <= (others => '0');

        if wr_en_i = '1' then

            logical_addr := to_integer(wr_addr_i);

            if logical_addr < DEPTH then

                bank_index := logical_addr mod NUM_BANKS;
                local_addr := logical_addr / NUM_BANKS;

                bank_wr_en(bank_index) <= '1';

                bank_wr_addr <= to_unsigned(
                    local_addr,
                    BANK_ADDR_WIDTH
                );

            end if;

        end if;

    end process write_decoder_proc;

    ------------------------------------------------------------------------
    -- Logical write address validation
    ------------------------------------------------------------------------

    -- synthesis translate_off

    write_validation_proc : process(clk_i)
    begin

        if rising_edge(clk_i) then

            if wr_en_i = '1' then

                assert not is_x(
                    std_logic_vector(wr_addr_i)
                )
                    report "Undefined logical write address"
                    severity failure;

                assert to_integer(wr_addr_i) < DEPTH
                    report "Logical write address out of range"
                    severity failure;

            end if;

        end if;

    end process write_validation_proc;

    -- synthesis translate_on

    ------------------------------------------------------------------------
    -- Parallel memory bank generation
    ------------------------------------------------------------------------

    gen_banks : for i in 0 to NUM_BANKS - 1 generate

        --------------------------------------------------------------------
        -- Packed address and data bus boundaries
        --------------------------------------------------------------------

        constant ADDR_LOW : natural :=
            i * BANK_ADDR_WIDTH;

        constant ADDR_HIGH : natural :=
            (i + 1) * BANK_ADDR_WIDTH - 1;

        constant DATA_LOW : natural :=
            i * DATA_WIDTH;

        constant DATA_HIGH : natural :=
            (i + 1) * DATA_WIDTH - 1;

        --------------------------------------------------------------------
        -- Local read address
        --------------------------------------------------------------------

        signal bank_rd_addr : bank_address_t;

    begin

        --------------------------------------------------------------------
        -- Extract bank read address
        --------------------------------------------------------------------

        bank_rd_addr <= unsigned(
            rd_addr_i(ADDR_HIGH downto ADDR_LOW)
        );

        --------------------------------------------------------------------
        -- Local read address validation
        --
        -- Reject unused padding locations in the final bank row.
        --------------------------------------------------------------------

        -- synthesis translate_off

        read_validation_proc : process(clk_i)

            variable logical_addr : natural;

        begin

            if rising_edge(clk_i) then

                if rd_en_i(i) = '1' then

                    assert not is_x(
                        std_logic_vector(bank_rd_addr)
                    )
                        report "Undefined bank read address"
                        severity failure;

                    assert to_integer(bank_rd_addr) < BANK_DEPTH
                        report "Local bank read address out of range"
                        severity failure;

                    logical_addr :=
                        to_integer(bank_rd_addr) *
                        NUM_BANKS + i;

                    assert logical_addr < DEPTH
                        report "Read access to unused bank location"
                        severity failure;

                end if;

            end if;

        end process read_validation_proc;

        -- synthesis translate_on

        --------------------------------------------------------------------
        -- Memory bank instance
        --------------------------------------------------------------------

        memory_inst : entity work.tpu_matrix_memory
            generic map (
                DATA_WIDTH => DATA_WIDTH,
                DEPTH      => BANK_DEPTH,
                MEM_STYLE  => MEM_STYLE
            )
            port map (
                clk_i     => clk_i,

                wr_en_i   => bank_wr_en(i),
                wr_addr_i => bank_wr_addr,
                wr_data_i => wr_data_i,

                rd_en_i   => rd_en_i(i),
                rd_addr_i => bank_rd_addr,
                rd_data_o => bank_rd_data(i)
            );

        --------------------------------------------------------------------
        -- Pack bank read data into the output bus
        --------------------------------------------------------------------

        rd_data_o(
            DATA_HIGH downto DATA_LOW
        ) <= bank_rd_data(i);

    end generate gen_banks;

end architecture rtl;
