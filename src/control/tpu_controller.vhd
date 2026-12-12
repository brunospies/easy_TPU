
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_controller.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Matrix multiplication controller responsible for memory
--   addressing, bank conflict resolution, operand distribution,
--   parallel MAC scheduling and result storage.
--   Supports arbitrary matrix dimensions and configurable
--   processing parallelism.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_controller is
    generic (
        M : positive := DEFAULT_M;
        N : positive := DEFAULT_N;
        P : positive := DEFAULT_P;

        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

        DSP_COUNT   : positive := DEFAULT_DSP_COUNT;
        PARALLELISM : positive := DEFAULT_PARALLELISM;

        NUM_BANKS : positive := DSP_COUNT;

        ACC_WIDTH : positive :=
            accumulator_width(DATA_WIDTH, N)
    );
    port (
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
        -- Matrix A memory interface
        --------------------------------------------------------------------

        a_rd_en_o : out std_logic_vector(
            NUM_BANKS - 1 downto 0
        );

        a_rd_addr_o : out std_logic_vector(
            NUM_BANKS * addr_width(
                ceil_div(M * N, NUM_BANKS)
            ) - 1 downto 0
        );

        a_rd_data_i : in std_logic_vector(
            NUM_BANKS * DATA_WIDTH - 1 downto 0
        );

        --------------------------------------------------------------------
        -- Matrix B memory interface
        --------------------------------------------------------------------

        b_rd_en_o : out std_logic_vector(
            NUM_BANKS - 1 downto 0
        );

        b_rd_addr_o : out std_logic_vector(
            NUM_BANKS * addr_width(
                ceil_div(N * P, NUM_BANKS)
            ) - 1 downto 0
        );

        b_rd_data_i : in std_logic_vector(
            NUM_BANKS * DATA_WIDTH - 1 downto 0
        );

        --------------------------------------------------------------------
        -- Compute array control interface
        --------------------------------------------------------------------

        compute_en_o : out std_logic;

        pe_en_o : out std_logic_vector(
            PARALLELISM - 1 downto 0
        );

        pe_clear_o : out std_logic_vector(
            PARALLELISM - 1 downto 0
        );

        lane_en_o : out std_logic_vector(
            DSP_COUNT - 1 downto 0
        );

        compute_a_o : out std_logic_vector(
            DSP_COUNT * DATA_WIDTH - 1 downto 0
        );

        compute_b_o : out std_logic_vector(
            DSP_COUNT * DATA_WIDTH - 1 downto 0
        );

        compute_result_i : in std_logic_vector(
            PARALLELISM * ACC_WIDTH - 1 downto 0
        );

        --------------------------------------------------------------------
        -- Matrix C memory interface
        --------------------------------------------------------------------

        c_wr_en_o : out std_logic;

        c_wr_addr_o : out unsigned(
            addr_width(M * P) - 1 downto 0
        );

        c_wr_data_o : out std_logic_vector(
            ACC_WIDTH - 1 downto 0
        )
    );
end entity tpu_controller;


architecture rtl of tpu_controller is

    ------------------------------------------------------------------------
    -- Architecture configuration
    ------------------------------------------------------------------------

    constant A_DEPTH : positive := M * N;
    constant B_DEPTH : positive := N * P;
    constant C_DEPTH : positive := M * P;

    constant A_BANK_DEPTH : positive :=
        ceil_div(A_DEPTH, NUM_BANKS);

    constant B_BANK_DEPTH : positive :=
        ceil_div(B_DEPTH, NUM_BANKS);

    constant A_BANK_ADDR_WIDTH : positive :=
        addr_width(A_BANK_DEPTH);

    constant B_BANK_ADDR_WIDTH : positive :=
        addr_width(B_BANK_DEPTH);

    constant C_ADDR_WIDTH : positive :=
        addr_width(C_DEPTH);

    ------------------------------------------------------------------------
    -- Safe MAC group size
    --
    -- Prevent division by zero before configuration assertions
    -- are evaluated.
    ------------------------------------------------------------------------

    function get_macs_per_pe return positive is
    begin

        if DSP_COUNT >= PARALLELISM then
            return DSP_COUNT / PARALLELISM;
        else
            return 1;
        end if;

    end function get_macs_per_pe;

    constant MACS_PER_PE : positive :=
        get_macs_per_pe;

    ------------------------------------------------------------------------
    -- State machine
    ------------------------------------------------------------------------

    type state_t is (
        IDLE,
        CLEAR_PES,
        ISSUE_READ,
        ACCUMULATE,
        STORE_RESULT,
        FINISH
    );

    signal state_reg : state_t := IDLE;

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    subtype lane_mask_t is
        std_logic_vector(DSP_COUNT - 1 downto 0);

    subtype bank_mask_t is
        std_logic_vector(NUM_BANKS - 1 downto 0);

    type bank_index_array_t is array (
        0 to DSP_COUNT - 1
    ) of natural range 0 to NUM_BANKS - 1;

    type a_address_array_t is array (
        0 to NUM_BANKS - 1
    ) of natural range 0 to A_DEPTH - 1;

    type b_address_array_t is array (
        0 to NUM_BANKS - 1
    ) of natural range 0 to B_DEPTH - 1;

    constant NO_LANES : lane_mask_t :=
        (others => '0');

    ------------------------------------------------------------------------
    -- Execution registers
    ------------------------------------------------------------------------

    signal start_prev_reg : std_logic := '0';

    signal cycle_count_reg :
        unsigned(31 downto 0) := (others => '0');

    -- First logical C address of the current output batch.

    signal batch_base_reg :
        natural range 0 to C_DEPTH - 1 := 0;

    -- First k index of the current accumulation group.

    signal k_base_reg :
        natural range 0 to N - 1 := 0;

    -- PE currently being written to matrix C.

    signal store_pe_reg :
        natural range 0 to PARALLELISM - 1 := 0;

    ------------------------------------------------------------------------
    -- Pending and selected MAC operations
    ------------------------------------------------------------------------

    signal pending_reg : lane_mask_t :=
        (others => '0');

    signal selected_reg : lane_mask_t :=
        (others => '0');

    signal selected_next : lane_mask_t;

    ------------------------------------------------------------------------
    -- Registered operand routing
    ------------------------------------------------------------------------

    signal a_bank_map_reg : bank_index_array_t :=
        (others => 0);

    signal b_bank_map_reg : bank_index_array_t :=
        (others => 0);

    signal a_bank_map_next : bank_index_array_t;
    signal b_bank_map_next : bank_index_array_t;

    ------------------------------------------------------------------------
    -- Memory scheduler outputs
    ------------------------------------------------------------------------

    signal sched_a_en : bank_mask_t;
    signal sched_b_en : bank_mask_t;

    signal sched_a_addr : std_logic_vector(
        NUM_BANKS * A_BANK_ADDR_WIDTH - 1 downto 0
    );

    signal sched_b_addr : std_logic_vector(
        NUM_BANKS * B_BANK_ADDR_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Generate valid MAC mask for a group of dot products
    --
    -- Disables lanes outside the matrix dimensions.
    ------------------------------------------------------------------------

    function make_pending_mask(
        batch_base : natural;
        k_base     : natural
    ) return lane_mask_t is

        variable mask_value : lane_mask_t :=
            (others => '0');

        variable pe_index    : natural;
        variable lane_index  : natural;
        variable c_index     : natural;
        variable k_index     : natural;

    begin

        for mac in 0 to DSP_COUNT - 1 loop

            pe_index   := mac / MACS_PER_PE;
            lane_index := mac mod MACS_PER_PE;

            c_index := batch_base + pe_index;
            k_index := k_base + lane_index;

            if pe_index < PARALLELISM and
               c_index < C_DEPTH and
               k_index < N
            then

                mask_value(mac) := '1';

            end if;

        end loop;

        return mask_value;

    end function make_pending_mask;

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

    assert ACC_WIDTH >= accumulator_width(DATA_WIDTH, N)
        report "Controller accumulator width is too small"
        severity failure;

    ------------------------------------------------------------------------
    -- Execution status
    ------------------------------------------------------------------------

    busy_o <= '1' when
        state_reg /= IDLE and
        state_reg /= FINISH
        else '0';

    done_o <= '1' when
        state_reg = FINISH
        else '0';

    cycle_count_o <= cycle_count_reg;

    ------------------------------------------------------------------------
    -- Memory bank scheduler
    --
    -- Greedy scheduling:
    --   1. Inspect each pending MAC operation.
    --   2. Calculate logical A and B addresses.
    --   3. Check both memory banks for conflicts.
    --   4. Select compatible operations.
    --
    -- Multiple MACs may share the same memory address.
    ------------------------------------------------------------------------

    scheduler_proc : process(all)

        variable a_used : bank_mask_t;
        variable b_used : bank_mask_t;

        variable a_requested : a_address_array_t;
        variable b_requested : b_address_array_t;

        variable selected_mask : lane_mask_t;

        variable a_routes : bank_index_array_t;
        variable b_routes : bank_index_array_t;

        variable a_addr_bus : std_logic_vector(
            NUM_BANKS * A_BANK_ADDR_WIDTH - 1 downto 0
        );

        variable b_addr_bus : std_logic_vector(
            NUM_BANKS * B_BANK_ADDR_WIDTH - 1 downto 0
        );

        variable pe_index   : natural;
        variable lane_index : natural;

        variable c_index : natural;
        variable i_index : natural;
        variable j_index : natural;
        variable k_index : natural;

        variable a_address : natural;
        variable b_address : natural;

        variable a_bank : natural;
        variable b_bank : natural;

        variable a_available : boolean;
        variable b_available : boolean;

    begin

        --------------------------------------------------------------------
        -- Default assignments
        --------------------------------------------------------------------

        a_used := (others => '0');
        b_used := (others => '0');

        a_requested := (others => 0);
        b_requested := (others => 0);

        selected_mask := (others => '0');

        a_routes := (others => 0);
        b_routes := (others => 0);

        a_addr_bus := (others => '0');
        b_addr_bus := (others => '0');

        --------------------------------------------------------------------
        -- Schedule pending operations
        --------------------------------------------------------------------

        if state_reg = ISSUE_READ then

            for mac in 0 to DSP_COUNT - 1 loop

                if pending_reg(mac) = '1' then

                    --------------------------------------------------------
                    -- Determine matrix coordinates
                    --------------------------------------------------------

                    pe_index :=
                        mac / MACS_PER_PE;

                    lane_index :=
                        mac mod MACS_PER_PE;

                    c_index :=
                        batch_base_reg + pe_index;

                    i_index := c_index / P;
                    j_index := c_index mod P;

                    k_index :=
                        k_base_reg + lane_index;

                    --------------------------------------------------------
                    -- Logical matrix addresses
                    --
                    -- A is stored in row-major order.
                    -- B is stored in transposed order.
                    --------------------------------------------------------

                    a_address :=
                        i_index * N + k_index;

                    b_address :=
                        j_index * N + k_index;

                    --------------------------------------------------------
                    -- Memory bank selection
                    --------------------------------------------------------

                    a_bank := a_address mod NUM_BANKS;
                    b_bank := b_address mod NUM_BANKS;

                    --------------------------------------------------------
                    -- Bank conflict detection
                    --
                    -- A bank can be shared if all requests target
                    -- the same logical address.
                    --------------------------------------------------------

                    a_available :=
                        a_used(a_bank) = '0' or
                        a_requested(a_bank) = a_address;

                    b_available :=
                        b_used(b_bank) = '0' or
                        b_requested(b_bank) = b_address;

                    --------------------------------------------------------
                    -- Accept operation only when both operands
                    -- can be fetched in the same read round.
                    --------------------------------------------------------

                    if a_available and b_available then

                        selected_mask(mac) := '1';

                        a_used(a_bank) := '1';
                        b_used(b_bank) := '1';

                        a_requested(a_bank) := a_address;
                        b_requested(b_bank) := b_address;

                        a_routes(mac) := a_bank;
                        b_routes(mac) := b_bank;

                    end if;

                end if;

            end loop;

        end if;

        --------------------------------------------------------------------
        -- Pack local read addresses
        --------------------------------------------------------------------

        for bank in 0 to NUM_BANKS - 1 loop

            if a_used(bank) = '1' then

                a_addr_bus(
                    (bank + 1) * A_BANK_ADDR_WIDTH - 1
                    downto bank * A_BANK_ADDR_WIDTH
                ) := std_logic_vector(
                    to_unsigned(
                        a_requested(bank) / NUM_BANKS,
                        A_BANK_ADDR_WIDTH
                    )
                );

            end if;

            if b_used(bank) = '1' then

                b_addr_bus(
                    (bank + 1) * B_BANK_ADDR_WIDTH - 1
                    downto bank * B_BANK_ADDR_WIDTH
                ) := std_logic_vector(
                    to_unsigned(
                        b_requested(bank) / NUM_BANKS,
                        B_BANK_ADDR_WIDTH
                    )
                );

            end if;

        end loop;

        --------------------------------------------------------------------
        -- Scheduler output assignments
        --------------------------------------------------------------------

        selected_next <= selected_mask;

        a_bank_map_next <= a_routes;
        b_bank_map_next <= b_routes;

        sched_a_en <= a_used;
        sched_b_en <= b_used;

        sched_a_addr <= a_addr_bus;
        sched_b_addr <= b_addr_bus;

    end process scheduler_proc;

    ------------------------------------------------------------------------
    -- Datapath control
    --
    -- Generates memory, MAC and result storage control signals.
    ------------------------------------------------------------------------

    datapath_proc : process(all)

        variable a_bank : natural;
        variable b_bank : natural;

        variable c_index : natural;

        variable active_pes : std_logic_vector(
            PARALLELISM - 1 downto 0
        );

    begin

        --------------------------------------------------------------------
        -- Default output assignments
        --------------------------------------------------------------------

        a_rd_en_o   <= (others => '0');
        a_rd_addr_o <= (others => '0');

        b_rd_en_o   <= (others => '0');
        b_rd_addr_o <= (others => '0');

        compute_en_o <= '0';

        pe_en_o    <= (others => '0');
        pe_clear_o <= (others => '0');
        lane_en_o  <= (others => '0');

        compute_a_o <= (others => '0');
        compute_b_o <= (others => '0');

        c_wr_en_o   <= '0';
        c_wr_addr_o <= (others => '0');
        c_wr_data_o <= (others => '0');

        active_pes := (others => '0');

        --------------------------------------------------------------------
        -- Disable external operations during reset
        --------------------------------------------------------------------

        if rst_i = '0' then

            case state_reg is

                ------------------------------------------------------------
                -- Idle
                ------------------------------------------------------------

                when IDLE =>

                    null;

                ------------------------------------------------------------
                -- Clear all processing elements
                ------------------------------------------------------------

                when CLEAR_PES =>

                    pe_clear_o <= (others => '1');

                ------------------------------------------------------------
                -- Issue synchronous memory reads
                ------------------------------------------------------------

                when ISSUE_READ =>

                    a_rd_en_o   <= sched_a_en;
                    a_rd_addr_o <= sched_a_addr;

                    b_rd_en_o   <= sched_b_en;
                    b_rd_addr_o <= sched_b_addr;

                ------------------------------------------------------------
                -- Route operands and execute selected MACs
                ------------------------------------------------------------

                when ACCUMULATE =>

                    compute_en_o <= '1';
                    lane_en_o    <= selected_reg;

                    for mac in 0 to DSP_COUNT - 1 loop

                        if selected_reg(mac) = '1' then

                            active_pes(mac / MACS_PER_PE) := '1';

                            a_bank := a_bank_map_reg(mac);
                            b_bank := b_bank_map_reg(mac);

                            compute_a_o( (mac + 1) * DATA_WIDTH - 1 downto mac * DATA_WIDTH) <= a_rd_data_i( (a_bank + 1) * DATA_WIDTH - 1 downto a_bank * DATA_WIDTH );

                            compute_b_o( (mac + 1) * DATA_WIDTH - 1 downto mac * DATA_WIDTH ) <= b_rd_data_i( (b_bank + 1) * DATA_WIDTH - 1 downto b_bank * DATA_WIDTH );

                        end if;

                    end loop;

                    pe_en_o <= active_pes;

                ------------------------------------------------------------
                -- Store one processing element result
                ------------------------------------------------------------

                when STORE_RESULT =>

                    c_index :=
                        batch_base_reg + store_pe_reg;

                    if c_index < C_DEPTH then

                        c_wr_en_o <= '1';

                        c_wr_addr_o <= to_unsigned(
                            c_index,
                            C_ADDR_WIDTH
                        );

                        c_wr_data_o <= compute_result_i(
                            (store_pe_reg + 1) * ACC_WIDTH - 1
                            downto store_pe_reg * ACC_WIDTH
                        );

                    end if;

                ------------------------------------------------------------
                -- Execution completed
                ------------------------------------------------------------

                when FINISH =>

                    null;

            end case;

        end if;

    end process datapath_proc;

    ------------------------------------------------------------------------
    -- Sequential control
    ------------------------------------------------------------------------

    control_proc : process(clk_i)

        variable remaining_mask : lane_mask_t;

    begin

        if rising_edge(clk_i) then

            if rst_i = '1' then

                state_reg <= IDLE;

                start_prev_reg <= '0';

                cycle_count_reg <= (others => '0');

                batch_base_reg <= 0;
                k_base_reg     <= 0;
                store_pe_reg   <= 0;

                pending_reg  <= (others => '0');
                selected_reg <= (others => '0');

                a_bank_map_reg <= (others => 0);
                b_bank_map_reg <= (others => 0);

            else

                ------------------------------------------------------------
                -- Start edge detection
                ------------------------------------------------------------

                start_prev_reg <= start_i;

                ------------------------------------------------------------
                -- Execution cycle counter
                ------------------------------------------------------------

                if state_reg /= IDLE and
                   state_reg /= FINISH
                then

                    cycle_count_reg <=
                        cycle_count_reg + 1;

                end if;

                ------------------------------------------------------------
                -- State machine
                ------------------------------------------------------------

                case state_reg is

                    --------------------------------------------------------
                    -- Wait for a new start request
                    --------------------------------------------------------

                    when IDLE =>

                        if start_i = '1' and
                           start_prev_reg = '0'
                        then

                            cycle_count_reg <=
                                (others => '0');

                            batch_base_reg <= 0;
                            k_base_reg     <= 0;
                            store_pe_reg   <= 0;

                            pending_reg  <= NO_LANES;
                            selected_reg <= NO_LANES;

                            state_reg <= CLEAR_PES;

                        end if;

                    --------------------------------------------------------
                    -- Initialize a new batch of output elements
                    --------------------------------------------------------

                    when CLEAR_PES =>

                        k_base_reg   <= 0;
                        store_pe_reg <= 0;

                        pending_reg <= make_pending_mask(
                            batch_base_reg,
                            0
                        );

                        selected_reg <= NO_LANES;

                        state_reg <= ISSUE_READ;

                    --------------------------------------------------------
                    -- Register selected operations and routing
                    --------------------------------------------------------

                    when ISSUE_READ =>

                        -- synthesis translate_off

                        assert selected_next /= NO_LANES
                            report "Memory scheduler made no progress"
                            severity failure;

                        -- synthesis translate_on

                        selected_reg <= selected_next;

                        a_bank_map_reg <= a_bank_map_next;
                        b_bank_map_reg <= b_bank_map_next;

                        state_reg <= ACCUMULATE;

                    --------------------------------------------------------
                    -- Execute selected operations
                    --------------------------------------------------------

                    when ACCUMULATE =>

                        remaining_mask :=
                            pending_reg and not selected_reg;

                        selected_reg <= NO_LANES;

                        if remaining_mask /= NO_LANES then

                            ------------------------------------------------
                            -- Bank conflicts left pending operations.
                            ------------------------------------------------

                            pending_reg <= remaining_mask;

                            state_reg <= ISSUE_READ;

                        elsif k_base_reg + MACS_PER_PE < N then

                            ------------------------------------------------
                            -- Advance to the next k group.
                            ------------------------------------------------

                            k_base_reg <=
                                k_base_reg + MACS_PER_PE;

                            pending_reg <= make_pending_mask(
                                batch_base_reg,
                                k_base_reg + MACS_PER_PE
                            );

                            state_reg <= ISSUE_READ;

                        else

                            ------------------------------------------------
                            -- All dot products in the batch are complete.
                            ------------------------------------------------

                            pending_reg <= NO_LANES;

                            store_pe_reg <= 0;

                            state_reg <= STORE_RESULT;

                        end if;

                    --------------------------------------------------------
                    -- Write completed PE results to matrix C
                    --------------------------------------------------------

                    when STORE_RESULT =>

                        if store_pe_reg + 1 < PARALLELISM and
                           batch_base_reg + store_pe_reg + 1
                           < C_DEPTH
                        then

                            ------------------------------------------------
                            -- Store the next PE in the current batch.
                            ------------------------------------------------

                            store_pe_reg <= store_pe_reg + 1;

                        elsif batch_base_reg + PARALLELISM
                              < C_DEPTH
                        then

                            ------------------------------------------------
                            -- Start the next output batch.
                            ------------------------------------------------

                            batch_base_reg <=
                                batch_base_reg + PARALLELISM;

                            state_reg <= CLEAR_PES;

                        else

                            ------------------------------------------------
                            -- Last matrix C element has been written.
                            ------------------------------------------------

                            state_reg <= FINISH;

                        end if;

                    --------------------------------------------------------
                    -- Generate a one-cycle completion pulse
                    --------------------------------------------------------

                    when FINISH =>

                        state_reg <= IDLE;

                end case;

            end if;

        end if;

    end process control_proc;

end architecture rtl;