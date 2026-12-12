
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : TPU_top.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Top-level integration of the parameterizable matrix
--   multiplication accelerator. Integrates banked input memories,
--   parallel compute array, execution controller and result memory.
--   Provides a native row-major matrix loading interface with
--   automatic address transposition for matrix B.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity TPU_top is
    generic (
        --------------------------------------------------------------------
        -- Matrix dimensions
        --------------------------------------------------------------------

        M : positive := DEFAULT_M;
        N : positive := DEFAULT_N;
        P : positive := DEFAULT_P;

        --------------------------------------------------------------------
        -- Arithmetic configuration
        --------------------------------------------------------------------

        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

        ACC_WIDTH : positive :=
            accumulator_width(DATA_WIDTH, N);

        --------------------------------------------------------------------
        -- Hardware architecture
        --------------------------------------------------------------------

        DSP_COUNT   : positive := DEFAULT_DSP_COUNT;
        PARALLELISM : positive := DEFAULT_PARALLELISM;

        NUM_BANKS : positive := DSP_COUNT;

        --------------------------------------------------------------------
        -- Memory resource configuration
        --------------------------------------------------------------------

        A_MEM_STYLE : string := DEFAULT_MEM_STYLE;
        B_MEM_STYLE : string := DEFAULT_MEM_STYLE;
        C_MEM_STYLE : string := DEFAULT_MEM_STYLE
    );
    port (
        --------------------------------------------------------------------
        -- Clock and reset
        --------------------------------------------------------------------

        clk_i : in std_logic;
        rst_i : in std_logic;

        --------------------------------------------------------------------
        -- Execution control
        --------------------------------------------------------------------

        start_i : in  std_logic;
        busy_o  : out std_logic;
        done_o  : out std_logic;

        cycle_count_o : out unsigned(31 downto 0);

        --------------------------------------------------------------------
        -- Matrix A loading interface
        --
        -- External addressing: row-major
        -- Address = i * N + k
        --------------------------------------------------------------------

        a_wr_en_i : in std_logic;

        a_wr_addr_i : in unsigned(
            addr_width(M * N) - 1 downto 0
        );

        a_wr_data_i : in std_logic_vector(
            DATA_WIDTH - 1 downto 0
        );

        --------------------------------------------------------------------
        -- Matrix B loading interface
        --
        -- External addressing: row-major
        -- Address = k * P + j
        --
        -- Internal addressing: transposed
        -- Address = j * N + k
        --------------------------------------------------------------------

        b_wr_en_i : in std_logic;

        b_wr_addr_i : in unsigned(
            addr_width(N * P) - 1 downto 0
        );

        b_wr_data_i : in std_logic_vector(
            DATA_WIDTH - 1 downto 0
        );

        --------------------------------------------------------------------
        -- Matrix C read interface
        --
        -- External addressing: row-major
        -- Address = i * P + j
        --------------------------------------------------------------------

        c_rd_en_i : in std_logic;

        c_rd_addr_i : in unsigned(
            addr_width(M * P) - 1 downto 0
        );

        c_rd_data_o : out std_logic_vector(
            ACC_WIDTH - 1 downto 0
        )
    );
end entity TPU_top;


architecture rtl of TPU_top is

    ------------------------------------------------------------------------
    -- Matrix memory configuration
    ------------------------------------------------------------------------

    constant A_DEPTH : positive := M * N;
    constant B_DEPTH : positive := N * P;
    constant C_DEPTH : positive := M * P;

    constant A_ADDR_WIDTH : positive :=
        addr_width(A_DEPTH);

    constant B_ADDR_WIDTH : positive :=
        addr_width(B_DEPTH);

    constant C_ADDR_WIDTH : positive :=
        addr_width(C_DEPTH);

    ------------------------------------------------------------------------
    -- Bank configuration
    ------------------------------------------------------------------------

    constant A_BANK_DEPTH : positive :=
        ceil_div(A_DEPTH, NUM_BANKS);

    constant B_BANK_DEPTH : positive :=
        ceil_div(B_DEPTH, NUM_BANKS);

    constant A_BANK_ADDR_WIDTH : positive :=
        addr_width(A_BANK_DEPTH);

    constant B_BANK_ADDR_WIDTH : positive :=
        addr_width(B_BANK_DEPTH);

    ------------------------------------------------------------------------
    -- Internal execution status
    ------------------------------------------------------------------------

    signal busy : std_logic;
    signal done : std_logic;

    ------------------------------------------------------------------------
    -- Matrix A internal write interface
    ------------------------------------------------------------------------

    signal a_wr_en : std_logic;

    ------------------------------------------------------------------------
    -- Matrix A internal read interface
    ------------------------------------------------------------------------

    signal a_rd_en : std_logic_vector(
        NUM_BANKS - 1 downto 0
    );

    signal a_rd_addr : std_logic_vector(
        NUM_BANKS * A_BANK_ADDR_WIDTH - 1 downto 0
    );

    signal a_rd_data : std_logic_vector(
        NUM_BANKS * DATA_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Matrix B internal write interface
    ------------------------------------------------------------------------

    signal b_wr_en : std_logic;

    signal b_wr_addr : unsigned(
        B_ADDR_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Matrix B internal read interface
    ------------------------------------------------------------------------

    signal b_rd_en : std_logic_vector(
        NUM_BANKS - 1 downto 0
    );

    signal b_rd_addr : std_logic_vector(
        NUM_BANKS * B_BANK_ADDR_WIDTH - 1 downto 0
    );

    signal b_rd_data : std_logic_vector(
        NUM_BANKS * DATA_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Compute array control interface
    ------------------------------------------------------------------------

    signal compute_en : std_logic;

    signal pe_en : std_logic_vector(
        PARALLELISM - 1 downto 0
    );

    signal pe_clear : std_logic_vector(
        PARALLELISM - 1 downto 0
    );

    signal lane_en : std_logic_vector(
        DSP_COUNT - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Compute array datapath interface
    ------------------------------------------------------------------------

    signal compute_a : std_logic_vector(
        DSP_COUNT * DATA_WIDTH - 1 downto 0
    );

    signal compute_b : std_logic_vector(
        DSP_COUNT * DATA_WIDTH - 1 downto 0
    );

    signal compute_result : std_logic_vector(
        PARALLELISM * ACC_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Matrix C internal write interface
    ------------------------------------------------------------------------

    signal c_wr_en : std_logic;

    signal c_wr_addr : unsigned(
        C_ADDR_WIDTH - 1 downto 0
    );

    signal c_wr_data : std_logic_vector(
        ACC_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Matrix C internal read enable
    ------------------------------------------------------------------------

    signal c_rd_en : std_logic;

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert DSP_COUNT >= PARALLELISM
        report "TPU_top: DSP_COUNT must be >= PARALLELISM"
        severity failure;

    assert DSP_COUNT mod PARALLELISM = 0
        report "TPU_top: DSP_COUNT must be divisible by PARALLELISM"
        severity failure;

    assert ACC_WIDTH >= accumulator_width(DATA_WIDTH, N)
        report "TPU_top: ACC_WIDTH is too small"
        severity failure;

    ------------------------------------------------------------------------
    -- External execution status
    ------------------------------------------------------------------------

    busy_o <= busy;
    done_o <= done;

    ------------------------------------------------------------------------
    -- Host memory access protection
    --
    -- Input matrices must not be modified during computation.
    -- Result reads are disabled while the accelerator is busy.
    -- All external memory operations are disabled during reset.
    ------------------------------------------------------------------------

    a_wr_en <= a_wr_en_i and not busy and not rst_i;

    c_rd_en <= c_rd_en_i and not busy and not rst_i;

    ------------------------------------------------------------------------
    -- Matrix B write address transposition
    --
    -- External row-major address:
    --     external_address = k * P + j
    --
    -- Recover matrix coordinates:
    --     k = external_address / P
    --     j = external_address mod P
    --
    -- Internal transposed address:
    --     internal_address = j * N + k
    ------------------------------------------------------------------------

    b_address_proc : process(all)

        variable external_address : natural;
        variable internal_address : natural;

        variable k_index : natural;
        variable j_index : natural;

    begin

        b_wr_en   <= '0';
        b_wr_addr <= (others => '0');

        if b_wr_en_i = '1' and
           busy = '0' and
           rst_i = '0'
        then

            external_address :=
                to_integer(b_wr_addr_i);

            if external_address < B_DEPTH then

                k_index := external_address / P;
                j_index := external_address mod P;

                internal_address :=
                    j_index * N + k_index;

                b_wr_addr <= to_unsigned(
                    internal_address,
                    B_ADDR_WIDTH
                );

                b_wr_en <= '1';

            end if;

        end if;

    end process b_address_proc;

    ------------------------------------------------------------------------
    -- Host interface validation
    ------------------------------------------------------------------------

    -- synthesis translate_off

    host_validation_proc : process(clk_i)
    begin

        if rising_edge(clk_i) then

            if rst_i = '0' then

                ------------------------------------------------------------
                -- Detect host access attempts while busy
                ------------------------------------------------------------

                if busy = '1' then

                    assert a_wr_en_i = '0'
                        report "TPU_top: Matrix A write ignored while busy"
                        severity warning;

                    assert b_wr_en_i = '0'
                        report "TPU_top: Matrix B write ignored while busy"
                        severity warning;

                    assert c_rd_en_i = '0'
                        report "TPU_top: Matrix C read ignored while busy"
                        severity warning;

                else

                    --------------------------------------------------------
                    -- Matrix A address validation
                    --------------------------------------------------------

                    if a_wr_en_i = '1' then

                        assert not is_x(
                            std_logic_vector(a_wr_addr_i)
                        )
                            report "TPU_top: Undefined matrix A address"
                            severity failure;

                        assert to_integer(a_wr_addr_i) < A_DEPTH
                            report "TPU_top: Matrix A address out of range"
                            severity failure;

                    end if;

                    --------------------------------------------------------
                    -- Matrix B address validation
                    --------------------------------------------------------

                    if b_wr_en_i = '1' then

                        assert not is_x(
                            std_logic_vector(b_wr_addr_i)
                        )
                            report "TPU_top: Undefined matrix B address"
                            severity failure;

                        assert to_integer(b_wr_addr_i) < B_DEPTH
                            report "TPU_top: Matrix B address out of range"
                            severity failure;

                    end if;

                    --------------------------------------------------------
                    -- Matrix C address validation
                    --------------------------------------------------------

                    if c_rd_en_i = '1' then

                        assert not is_x(
                            std_logic_vector(c_rd_addr_i)
                        )
                            report "TPU_top: Undefined matrix C address"
                            severity failure;

                        assert to_integer(c_rd_addr_i) < C_DEPTH
                            report "TPU_top: Matrix C address out of range"
                            severity failure;

                    end if;

                end if;

            end if;

        end if;

    end process host_validation_proc;

    -- synthesis translate_on

    ------------------------------------------------------------------------
    -- Matrix multiplication controller
    ------------------------------------------------------------------------

    controller_inst : entity work.tpu_controller
        generic map (
            M           => M,
            N           => N,
            P           => P,

            DATA_WIDTH  => DATA_WIDTH,
            ACC_WIDTH   => ACC_WIDTH,

            DSP_COUNT   => DSP_COUNT,
            PARALLELISM => PARALLELISM,
            NUM_BANKS   => NUM_BANKS
        )
        port map (
            clk_i => clk_i,
            rst_i => rst_i,

            ------------------------------------------------------------
            -- Execution control
            ------------------------------------------------------------

            start_i => start_i,
            busy_o  => busy,
            done_o  => done,

            cycle_count_o => cycle_count_o,

            ------------------------------------------------------------
            -- Matrix A read interface
            ------------------------------------------------------------

            a_rd_en_o   => a_rd_en,
            a_rd_addr_o => a_rd_addr,
            a_rd_data_i => a_rd_data,

            ------------------------------------------------------------
            -- Matrix B read interface
            ------------------------------------------------------------

            b_rd_en_o   => b_rd_en,
            b_rd_addr_o => b_rd_addr,
            b_rd_data_i => b_rd_data,

            ------------------------------------------------------------
            -- Compute array control
            ------------------------------------------------------------

            compute_en_o => compute_en,

            pe_en_o    => pe_en,
            pe_clear_o => pe_clear,
            lane_en_o  => lane_en,

            compute_a_o      => compute_a,
            compute_b_o      => compute_b,
            compute_result_i => compute_result,

            ------------------------------------------------------------
            -- Matrix C write interface
            ------------------------------------------------------------

            c_wr_en_o   => c_wr_en,
            c_wr_addr_o => c_wr_addr,
            c_wr_data_o => c_wr_data
        );

    ------------------------------------------------------------------------
    -- Matrix A memory
    --
    -- Stored in row-major order.
    ------------------------------------------------------------------------

    memory_a_inst : entity work.tpu_memory_bank
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            DEPTH      => A_DEPTH,
            NUM_BANKS  => NUM_BANKS,
            MEM_STYLE  => A_MEM_STYLE
        )
        port map (
            clk_i => clk_i,

            wr_en_i   => a_wr_en,
            wr_addr_i => a_wr_addr_i,
            wr_data_i => a_wr_data_i,

            rd_en_i   => a_rd_en,
            rd_addr_i => a_rd_addr,
            rd_data_o => a_rd_data
        );

    ------------------------------------------------------------------------
    -- Matrix B memory
    --
    -- Stored in transposed order.
    ------------------------------------------------------------------------

    memory_b_inst : entity work.tpu_memory_bank
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            DEPTH      => B_DEPTH,
            NUM_BANKS  => NUM_BANKS,
            MEM_STYLE  => B_MEM_STYLE
        )
        port map (
            clk_i => clk_i,

            wr_en_i   => b_wr_en,
            wr_addr_i => b_wr_addr,
            wr_data_i => b_wr_data_i,

            rd_en_i   => b_rd_en,
            rd_addr_i => b_rd_addr,
            rd_data_o => b_rd_data
        );

    ------------------------------------------------------------------------
    -- Parallel compute array
    ------------------------------------------------------------------------

    compute_inst : entity work.tpu_compute_array
        generic map (
            DATA_WIDTH  => DATA_WIDTH,
            ACC_WIDTH   => ACC_WIDTH,

            DSP_COUNT   => DSP_COUNT,
            PARALLELISM => PARALLELISM
        )
        port map (
            clk_i => clk_i,
            rst_i => rst_i,

            en_i => compute_en,

            pe_en_i    => pe_en,
            pe_clear_i => pe_clear,
            lane_en_i  => lane_en,

            a_i => compute_a,
            b_i => compute_b,

            result_o => compute_result
        );

    ------------------------------------------------------------------------
    -- Matrix C result memory
    --
    -- Stored in row-major order.
    -- Result width is ACC_WIDTH instead of DATA_WIDTH.
    ------------------------------------------------------------------------

    memory_c_inst : entity work.tpu_matrix_memory
        generic map (
            DATA_WIDTH => ACC_WIDTH,
            DEPTH      => C_DEPTH,
            MEM_STYLE  => C_MEM_STYLE
        )
        port map (
            clk_i => clk_i,

            wr_en_i   => c_wr_en,
            wr_addr_i => c_wr_addr,
            wr_data_i => c_wr_data,

            rd_en_i   => c_rd_en,
            rd_addr_i => c_rd_addr_i,
            rd_data_o => c_rd_data_o
        );

end architecture rtl;
