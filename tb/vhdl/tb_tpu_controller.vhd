
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_controller.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable integration testbench for the TPU controller.
--   Instantiates the actual memory banks, compute array and result
--   memory. Verifies autonomous matrix multiplication, scheduling,
--   execution control, arithmetic boundaries and cycle counting
--   against an independent mathematical reference model.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_controller_test is
    generic (
        M : positive := DEFAULT_M;
        N : positive := DEFAULT_N;
        P : positive := DEFAULT_P;

        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

        DSP_COUNT   : positive := DEFAULT_DSP_COUNT;
        PARALLELISM : positive := DEFAULT_PARALLELISM;
        NUM_BANKS   : positive := DSP_COUNT;

        MEM_STYLE : string := DEFAULT_MEM_STYLE
    );
    port (
        clk_i  : in  std_logic;
        done_o : out std_logic := '0'
    );
end entity tpu_controller_test;


architecture sim of tpu_controller_test is

    ------------------------------------------------------------------------
    -- Test configuration
    ------------------------------------------------------------------------

    constant A_DEPTH : positive := M * N;
    constant B_DEPTH : positive := N * P;
    constant C_DEPTH : positive := M * P;

    constant ACC_WIDTH : positive :=
        accumulator_width(DATA_WIDTH, N);

    constant MACS_PER_PE : positive :=
        DSP_COUNT / PARALLELISM;

    constant A_ADDR_WIDTH : positive :=
        addr_width(A_DEPTH);

    constant B_ADDR_WIDTH : positive :=
        addr_width(B_DEPTH);

    constant C_ADDR_WIDTH : positive :=
        addr_width(C_DEPTH);

    constant A_BANK_ADDR_WIDTH : positive :=
        addr_width(ceil_div(A_DEPTH, NUM_BANKS));

    constant B_BANK_ADDR_WIDTH : positive :=
        addr_width(ceil_div(B_DEPTH, NUM_BANKS));

    constant MAX_DATA : integer :=
        2**(DATA_WIDTH - 1) - 1;

    constant MIN_DATA : integer :=
        -2**(DATA_WIDTH - 1);

    constant DATA_RANGE : positive :=
        2**DATA_WIDTH;

    constant EXEC_TIMEOUT : time := 10 us;

    ------------------------------------------------------------------------
    -- Theoretical execution limits
    ------------------------------------------------------------------------

    constant NUM_BATCHES : positive :=
        ceil_div(C_DEPTH, PARALLELISM);

    constant IDEAL_ROUNDS : positive :=
        NUM_BATCHES * ceil_div(N, MACS_PER_PE);

    constant MIN_CYCLES : positive :=
        NUM_BATCHES + 2 * IDEAL_ROUNDS + C_DEPTH;

    constant MAX_CYCLES : positive :=
        NUM_BATCHES + 2 * M * N * P + C_DEPTH;

    ------------------------------------------------------------------------
    -- Matrix types
    ------------------------------------------------------------------------

    type matrix_t is array (
        natural range <>,
        natural range <>
    ) of integer;

    subtype matrix_a_t is
        matrix_t(0 to M - 1, 0 to N - 1);

    subtype matrix_b_t is
        matrix_t(0 to N - 1, 0 to P - 1);

    subtype matrix_c_t is
        matrix_t(0 to M - 1, 0 to P - 1);

    ------------------------------------------------------------------------
    -- Controller execution signals
    ------------------------------------------------------------------------

    signal rst   : std_logic := '0';
    signal start : std_logic := '0';

    signal busy : std_logic;
    signal done : std_logic;

    signal cycle_count : unsigned(31 downto 0);

    ------------------------------------------------------------------------
    -- Matrix A write interface
    ------------------------------------------------------------------------

    signal a_wr_en : std_logic := '0';

    signal a_wr_addr :
        unsigned(A_ADDR_WIDTH - 1 downto 0) :=
        (others => '0');

    signal a_wr_data :
        std_logic_vector(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    ------------------------------------------------------------------------
    -- Matrix A read interface
    ------------------------------------------------------------------------

    signal a_rd_en :
        std_logic_vector(NUM_BANKS - 1 downto 0);

    signal a_rd_addr : std_logic_vector(
        NUM_BANKS * A_BANK_ADDR_WIDTH - 1 downto 0
    );

    signal a_rd_data : std_logic_vector(
        NUM_BANKS * DATA_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Matrix B write interface
    ------------------------------------------------------------------------

    signal b_wr_en : std_logic := '0';

    signal b_wr_addr :
        unsigned(B_ADDR_WIDTH - 1 downto 0) :=
        (others => '0');

    signal b_wr_data :
        std_logic_vector(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    ------------------------------------------------------------------------
    -- Matrix B read interface
    ------------------------------------------------------------------------

    signal b_rd_en :
        std_logic_vector(NUM_BANKS - 1 downto 0);

    signal b_rd_addr : std_logic_vector(
        NUM_BANKS * B_BANK_ADDR_WIDTH - 1 downto 0
    );

    signal b_rd_data : std_logic_vector(
        NUM_BANKS * DATA_WIDTH - 1 downto 0
    );

    ------------------------------------------------------------------------
    -- Compute array interface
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
    -- Matrix C write interface
    ------------------------------------------------------------------------

    signal c_wr_en : std_logic;

    signal c_wr_addr :
        unsigned(C_ADDR_WIDTH - 1 downto 0);

    signal c_wr_data :
        std_logic_vector(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Matrix C read interface
    ------------------------------------------------------------------------

    signal c_rd_en : std_logic := '0';

    signal c_rd_addr :
        unsigned(C_ADDR_WIDTH - 1 downto 0) :=
        (others => '0');

    signal c_rd_data :
        std_logic_vector(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Independent execution monitor
    ------------------------------------------------------------------------

    signal monitor_clear : std_logic := '0';

    signal observed_cycles : natural := 0;
    signal observed_reads  : natural := 0;
    signal observed_accum  : natural := 0;
    signal observed_clears : natural := 0;
    signal observed_writes : natural := 0;
    signal observed_macs   : natural := 0;

    signal monitor_fail_count : natural := 0;

    ------------------------------------------------------------------------
    -- Utility functions
    ------------------------------------------------------------------------

    function config_name return string is
    begin

        return "M=" & integer'image(M) &
               " N=" & integer'image(N) &
               " P=" & integer'image(P) &
               " DSP=" & integer'image(DSP_COUNT) &
               " PE=" & integer'image(PARALLELISM) &
               " BANKS=" & integer'image(NUM_BANKS);

    end function config_name;

    function count_ones(
        value : std_logic_vector
    ) return natural is

        variable count_value : natural := 0;

    begin

        for i in value'range loop

            if value(i) = '1' then

                count_value := count_value + 1;

            end if;

        end loop;

        return count_value;

    end function count_ones;

begin

    ------------------------------------------------------------------------
    -- Device under test: controller
    ------------------------------------------------------------------------

    dut : entity work.tpu_controller
        generic map (
            M           => M,
            N           => N,
            P           => P,
            DATA_WIDTH  => DATA_WIDTH,
            DSP_COUNT   => DSP_COUNT,
            PARALLELISM => PARALLELISM,
            NUM_BANKS   => NUM_BANKS,
            ACC_WIDTH   => ACC_WIDTH
        )
        port map (
            clk_i => clk_i,
            rst_i => rst,

            start_i => start,
            busy_o  => busy,
            done_o  => done,

            cycle_count_o => cycle_count,

            a_rd_en_o   => a_rd_en,
            a_rd_addr_o => a_rd_addr,
            a_rd_data_i => a_rd_data,

            b_rd_en_o   => b_rd_en,
            b_rd_addr_o => b_rd_addr,
            b_rd_data_i => b_rd_data,

            compute_en_o => compute_en,

            pe_en_o    => pe_en,
            pe_clear_o => pe_clear,
            lane_en_o  => lane_en,

            compute_a_o      => compute_a,
            compute_b_o      => compute_b,
            compute_result_i => compute_result,

            c_wr_en_o   => c_wr_en,
            c_wr_addr_o => c_wr_addr,
            c_wr_data_o => c_wr_data
        );

    ------------------------------------------------------------------------
    -- Matrix A: banked input memory
    ------------------------------------------------------------------------

    memory_a_inst : entity work.tpu_memory_bank
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            DEPTH      => A_DEPTH,
            NUM_BANKS  => NUM_BANKS,
            MEM_STYLE  => MEM_STYLE
        )
        port map (
            clk_i     => clk_i,

            wr_en_i   => a_wr_en,
            wr_addr_i => a_wr_addr,
            wr_data_i => a_wr_data,

            rd_en_i   => a_rd_en,
            rd_addr_i => a_rd_addr,
            rd_data_o => a_rd_data
        );

    ------------------------------------------------------------------------
    -- Matrix B: transposed banked input memory
    ------------------------------------------------------------------------

    memory_b_inst : entity work.tpu_memory_bank
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            DEPTH      => B_DEPTH,
            NUM_BANKS  => NUM_BANKS,
            MEM_STYLE  => MEM_STYLE
        )
        port map (
            clk_i     => clk_i,

            wr_en_i   => b_wr_en,
            wr_addr_i => b_wr_addr,
            wr_data_i => b_wr_data,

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
            rst_i => rst,
            en_i  => compute_en,

            pe_en_i    => pe_en,
            pe_clear_i => pe_clear,
            lane_en_i  => lane_en,

            a_i => compute_a,
            b_i => compute_b,

            result_o => compute_result
        );

    ------------------------------------------------------------------------
    -- Matrix C: result memory
    ------------------------------------------------------------------------

    memory_c_inst : entity work.tpu_matrix_memory
        generic map (
            DATA_WIDTH => ACC_WIDTH,
            DEPTH      => C_DEPTH,
            MEM_STYLE  => MEM_STYLE
        )
        port map (
            clk_i     => clk_i,

            wr_en_i   => c_wr_en,
            wr_addr_i => c_wr_addr,
            wr_data_i => c_wr_data,

            rd_en_i   => c_rd_en,
            rd_addr_i => c_rd_addr,
            rd_data_o => c_rd_data
        );

    ------------------------------------------------------------------------
    -- Independent execution monitor
    ------------------------------------------------------------------------

    monitor_proc : process(clk_i)

        variable active_macs : natural;
        variable errors      : natural := 0;

        procedure monitor_check(
            constant condition : in boolean;
            constant message   : in string
        ) is
        begin

            if not condition then

                errors := errors + 1;

                assert false
                    report "[MONITOR FAIL] " &
                        config_name & " | " & message
                    severity error;

            end if;

        end procedure monitor_check;

    begin

        if rising_edge(clk_i) then

            if rst = '1' or monitor_clear = '1' then

                observed_cycles <= 0;
                observed_reads  <= 0;
                observed_accum  <= 0;
                observed_clears <= 0;
                observed_writes <= 0;
                observed_macs   <= 0;

            else

                ------------------------------------------------------------
                -- Count actual busy cycles
                ------------------------------------------------------------

                if busy = '1' then

                    observed_cycles <= observed_cycles + 1;

                end if;

                ------------------------------------------------------------
                -- Count memory read rounds
                ------------------------------------------------------------

                if count_ones(a_rd_en) > 0 or
                   count_ones(b_rd_en) > 0
                then

                    observed_reads <= observed_reads + 1;

                    monitor_check(
                        busy = '1',
                        "Memory read outside execution"
                    );

                    monitor_check(
                        count_ones(a_rd_en) > 0 and
                        count_ones(b_rd_en) > 0,
                        "Incomplete operand read round"
                    );

                end if;

                ------------------------------------------------------------
                -- Count PE clear cycles
                ------------------------------------------------------------

                if count_ones(pe_clear) > 0 then

                    observed_clears <= observed_clears + 1;

                    monitor_check(
                        count_ones(pe_clear) = PARALLELISM,
                        "Incomplete PE clear"
                    );

                    monitor_check(
                        busy = '1',
                        "PE clear outside execution"
                    );

                end if;

                ------------------------------------------------------------
                -- Count accumulation cycles and executed MACs
                ------------------------------------------------------------

                if compute_en = '1' then

                    observed_accum <= observed_accum + 1;

                    active_macs := 0;

                    for mac in 0 to DSP_COUNT - 1 loop

                        if lane_en(mac) = '1' and
                           pe_en(mac / MACS_PER_PE) = '1' and
                           pe_clear(mac / MACS_PER_PE) = '0'
                        then

                            active_macs := active_macs + 1;

                        end if;

                    end loop;

                    observed_macs <=
                        observed_macs + active_macs;

                    monitor_check(
                        active_macs > 0,
                        "Empty accumulation cycle"
                    );

                    monitor_check(
                        busy = '1',
                        "MAC execution outside busy state"
                    );

                end if;

                ------------------------------------------------------------
                -- Verify result write sequence
                ------------------------------------------------------------

                if c_wr_en = '1' then

                    monitor_check(
                        busy = '1',
                        "Result write outside execution"
                    );

                    monitor_check(
                        observed_writes < C_DEPTH,
                        "Too many result writes"
                    );

                    monitor_check(
                        to_integer(c_wr_addr) =
                            observed_writes,
                        "Unexpected result write address"
                    );

                    observed_writes <=
                        observed_writes + 1;

                end if;

            end if;

            monitor_fail_count <= errors;

        end if;

    end process monitor_proc;

    ------------------------------------------------------------------------
    -- Test stimulus
    ------------------------------------------------------------------------

    stim_proc : process

        --------------------------------------------------------------------
        -- Test counters
        --------------------------------------------------------------------

        variable test_count  : natural := 0;
        variable check_count : natural := 0;
        variable fail_count  : natural := 0;

        --------------------------------------------------------------------
        -- Mathematical reference matrices
        --------------------------------------------------------------------

        variable matrix_a : matrix_a_t;
        variable matrix_b : matrix_b_t;

        variable matrix_c_ref : matrix_c_t;
        variable matrix_c_dut : matrix_c_t;

        variable baseline_cycles : natural := 0;
        variable measured_cycles : natural := 0;

        --------------------------------------------------------------------
        -- Generic check procedure
        --------------------------------------------------------------------

        procedure check(
            constant condition : in boolean;
            constant message   : in string
        ) is
        begin

            check_count := check_count + 1;

            if not condition then

                fail_count := fail_count + 1;

                assert false
                    report "[FAIL] " &
                        config_name & " | " & message
                    severity error;

            end if;

        end procedure check;

        --------------------------------------------------------------------
        -- Start a new test case
        --------------------------------------------------------------------

        procedure start_test(
            constant test_name : in string
        ) is
        begin

            test_count := test_count + 1;

            report "[TEST] " &
                config_name & " | " & test_name
                severity note;

        end procedure start_test;

        --------------------------------------------------------------------
        -- Reset controller and compute array
        --------------------------------------------------------------------

        procedure reset_system is
        begin

            wait until falling_edge(clk_i);

            rst   <= '1';
            start <= '0';

            a_wr_en <= '0';
            b_wr_en <= '0';
            c_rd_en <= '0';

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(busy = '0', "Busy active after reset");
            check(done = '0', "Done active after reset");

            check(
                cycle_count = to_unsigned(0, 32),
                "Cycle counter not cleared"
            );

            check(
                c_wr_en = '0',
                "Result write active during reset"
            );

            check(
                compute_en = '0',
                "Compute enable active during reset"
            );

            check(
                count_ones(a_rd_en) = 0 and
                count_ones(b_rd_en) = 0,
                "Memory reads active during reset"
            );

            wait until falling_edge(clk_i);

            rst <= '0';

            wait until rising_edge(clk_i);
            wait for 1 ns;

        end procedure reset_system;

        --------------------------------------------------------------------
        -- Load matrix A in row-major order
        --------------------------------------------------------------------

        procedure load_matrix_a(
            constant values : in matrix_a_t
        ) is
        begin

            for i in 0 to M - 1 loop

                for k in 0 to N - 1 loop

                    wait until falling_edge(clk_i);

                    a_wr_en <= '1';

                    a_wr_addr <= to_unsigned(
                        i * N + k,
                        A_ADDR_WIDTH
                    );

                    a_wr_data <= std_logic_vector(
                        to_signed(
                            values(i, k),
                            DATA_WIDTH
                        )
                    );

                    wait until rising_edge(clk_i);

                end loop;

            end loop;

            wait until falling_edge(clk_i);

            a_wr_en <= '0';

        end procedure load_matrix_a;

        --------------------------------------------------------------------
        -- Load matrix B in transposed order
        --------------------------------------------------------------------

        procedure load_matrix_b(
            constant values : in matrix_b_t
        ) is
        begin

            for j in 0 to P - 1 loop

                for k in 0 to N - 1 loop

                    wait until falling_edge(clk_i);

                    b_wr_en <= '1';

                    b_wr_addr <= to_unsigned(
                        j * N + k,
                        B_ADDR_WIDTH
                    );

                    b_wr_data <= std_logic_vector(
                        to_signed(
                            values(k, j),
                            DATA_WIDTH
                        )
                    );

                    wait until rising_edge(clk_i);

                end loop;

            end loop;

            wait until falling_edge(clk_i);

            b_wr_en <= '0';

        end procedure load_matrix_b;

        --------------------------------------------------------------------
        -- Compute independent mathematical reference
        --------------------------------------------------------------------

        procedure compute_reference is
        begin

            for i in 0 to M - 1 loop

                for j in 0 to P - 1 loop

                    matrix_c_ref(i, j) := 0;

                    for k in 0 to N - 1 loop

                        matrix_c_ref(i, j) :=
                            matrix_c_ref(i, j) +
                            matrix_a(i, k) *
                            matrix_b(k, j);

                    end loop;

                end loop;

            end loop;

        end procedure compute_reference;

        --------------------------------------------------------------------
        -- Prepare matrices for execution
        --------------------------------------------------------------------

        procedure prepare_matrices is
        begin

            check(
                busy = '0',
                "Attempt to load matrices while busy"
            );

            compute_reference;

            load_matrix_a(matrix_a);
            load_matrix_b(matrix_b);

        end procedure prepare_matrices;

        --------------------------------------------------------------------
        -- Reset independent execution counters
        --------------------------------------------------------------------

        procedure clear_monitor is
        begin

            wait until falling_edge(clk_i);

            monitor_clear <= '1';

            wait until rising_edge(clk_i);

            wait until falling_edge(clk_i);

            monitor_clear <= '0';

        end procedure clear_monitor;

        --------------------------------------------------------------------
        -- Verify execution statistics
        --------------------------------------------------------------------

        procedure check_execution is

            variable expected_cycles : natural;

        begin

            measured_cycles := to_integer(cycle_count);

            expected_cycles :=
                observed_clears +
                observed_reads +
                observed_accum +
                observed_writes;

            check(
                measured_cycles = observed_cycles,
                "Cycle counter differs from observed busy cycles"
            );

            check(
                measured_cycles = expected_cycles,
                "Cycle count differs from observed operations"
            );

            check(
                observed_reads = observed_accum,
                "Read/accumulation round mismatch"
            );

            check(
                observed_clears = NUM_BATCHES,
                "Incorrect number of PE clear cycles"
            );

            check(
                observed_writes = C_DEPTH,
                "Incorrect number of result writes"
            );

            check(
                observed_macs = M * N * P,
                "Incorrect number of executed MAC operations"
            );

            check(
                observed_reads >= IDEAL_ROUNDS,
                "Read count below theoretical minimum"
            );

            check(
                measured_cycles >= MIN_CYCLES,
                "Execution below minimum cycle count"
            );

            check(
                measured_cycles <= MAX_CYCLES,
                "Execution above maximum cycle count"
            );

            if baseline_cycles = 0 then

                baseline_cycles := measured_cycles;

            else

                check(
                    measured_cycles = baseline_cycles,
                    "Unexpected execution latency variation"
                );

            end if;

            report "[PERF] " & config_name &
                " | Cycles=" &
                integer'image(measured_cycles) &
                " | Read rounds=" &
                integer'image(observed_reads) &
                " | Extra rounds=" &
                integer'image(
                    integer(observed_reads) -
                    integer(IDEAL_ROUNDS)
                ) &
                " | MAC operations=" &
                integer'image(observed_macs) &
                " | Result writes=" &
                integer'image(observed_writes)
                severity note;

        end procedure check_execution;

        --------------------------------------------------------------------
        -- Start autonomous matrix multiplication
        --
        -- hold_start:
        --   Keep start high until after execution.
        --
        -- inject_start:
        --   Generate an additional start edge while busy.
        --------------------------------------------------------------------

        procedure execute(
            constant hold_start   : in boolean := false;
            constant inject_start : in boolean := false
        ) is

            variable saved_cycles : unsigned(31 downto 0);

        begin

            check(
                busy = '0' and done = '0',
                "Controller not ready"
            );

            clear_monitor;

            ------------------------------------------------------------
            -- Start request
            ------------------------------------------------------------

            wait until falling_edge(clk_i);

            start <= '1';

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                busy = '1',
                "Controller did not accept start"
            );

            ------------------------------------------------------------
            -- Normal start pulse
            ------------------------------------------------------------

            if not hold_start then

                wait until falling_edge(clk_i);

                start <= '0';

            end if;

            ------------------------------------------------------------
            -- Optional start request during execution
            ------------------------------------------------------------

            if inject_start then

                wait until rising_edge(clk_i);
                wait for 1 ns;

                wait until falling_edge(clk_i);

                check(
                    busy = '1',
                    "Controller not busy before injected start"
                );

                start <= '1';

                wait until rising_edge(clk_i);
                wait for 1 ns;

                wait until falling_edge(clk_i);

                start <= '0';

            end if;

            ------------------------------------------------------------
            -- Wait for execution completion
            ------------------------------------------------------------

            if done /= '1' then

                wait until done = '1' for EXEC_TIMEOUT;

            end if;

            assert done = '1'
                report "CONTROLLER EXECUTION TIMEOUT: " &
                    config_name
                severity failure;

            wait for 1 ns;

            check(
                busy = '0',
                "Busy remains active after completion"
            );

            check_execution;

            saved_cycles := cycle_count;

            ------------------------------------------------------------
            -- Done must be a one-cycle pulse
            ------------------------------------------------------------

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                done = '0',
                "Done pulse longer than one cycle"
            );

            ------------------------------------------------------------
            -- Verify no automatic restart
            ------------------------------------------------------------

            for idle_cycle in 0 to 4 loop

                wait until rising_edge(clk_i);
                wait for 1 ns;

                check(
                    busy = '0',
                    "Unexpected automatic restart"
                );

                check(
                    done = '0',
                    "Unexpected completion pulse"
                );

                check(
                    c_wr_en = '0',
                    "Unexpected result write while idle"
                );

                check(
                    cycle_count = saved_cycles,
                    "Cycle counter changed while idle"
                );

            end loop;

            wait until falling_edge(clk_i);

            start <= '0';

            wait until rising_edge(clk_i);
            wait for 1 ns;

        end procedure execute;

        --------------------------------------------------------------------
        -- Read and verify every matrix C element
        --------------------------------------------------------------------

        procedure verify_matrix_c is
        begin

            for i in 0 to M - 1 loop

                for j in 0 to P - 1 loop

                    wait until falling_edge(clk_i);

                    c_rd_en <= '1';

                    c_rd_addr <= to_unsigned(
                        i * P + j,
                        C_ADDR_WIDTH
                    );

                    wait until rising_edge(clk_i);
                    wait for 1 ns;

                    check(
                        not is_x(c_rd_data),
                        "Undefined matrix C data"
                    );

                    check(
                        c_rd_data = std_logic_vector(
                            to_signed(
                                matrix_c_ref(i, j),
                                ACC_WIDTH
                            )
                        ),
                        "Matrix C(" &
                        integer'image(i) & "," &
                        integer'image(j) &
                        ") | Expected=" &
                        integer'image(matrix_c_ref(i, j)) &
                        " | Received=0x" &
                        to_hstring(c_rd_data)
                    );

                    if not is_x(c_rd_data) then

                        matrix_c_dut(i, j) :=
                            to_integer(signed(c_rd_data));

                    end if;

                end loop;

            end loop;

            wait until falling_edge(clk_i);

            c_rd_en <= '0';

        end procedure verify_matrix_c;

        --------------------------------------------------------------------
        -- Complete matrix multiplication test
        --------------------------------------------------------------------

        procedure run_matrix_test(
            constant hold_start   : in boolean := false;
            constant inject_start : in boolean := false
        ) is
        begin

            prepare_matrices;

            execute(
                hold_start   => hold_start,
                inject_start => inject_start
            );

            verify_matrix_c;

        end procedure run_matrix_test;

        --------------------------------------------------------------------
        -- Generate deterministic signed matrices
        --------------------------------------------------------------------

        procedure generate_matrices(
            constant seed : in natural
        ) is
        begin

            for i in 0 to M - 1 loop

                for k in 0 to N - 1 loop

                    matrix_a(i, k) :=
                        (
                            (i * 17 + k * 13 + seed * 31)
                            mod DATA_RANGE
                        ) + MIN_DATA;

                end loop;

            end loop;

            for k in 0 to N - 1 loop

                for j in 0 to P - 1 loop

                    matrix_b(k, j) :=
                        (
                            (k * 19 + j * 7 + seed * 23)
                            mod DATA_RANGE
                        ) + MIN_DATA;

                end loop;

            end loop;

        end procedure generate_matrices;

    begin

        report "========================================"
            severity note;

        report "Starting controller tests: " &
            config_name
            severity note;

        --------------------------------------------------------------------
        -- TC01: Initial reset
        --------------------------------------------------------------------

        start_test("TC01 - Initial reset");

        reset_system;

        --------------------------------------------------------------------
        -- TC02: Positive operands
        --------------------------------------------------------------------

        start_test("TC02 - Positive matrix multiplication");

        for i in 0 to M - 1 loop

            for k in 0 to N - 1 loop

                matrix_a(i, k) :=
                    (i + k) mod MAX_DATA + 1;

            end loop;

        end loop;

        for k in 0 to N - 1 loop

            for j in 0 to P - 1 loop

                matrix_b(k, j) :=
                    (k + j) mod MAX_DATA + 1;

            end loop;

        end loop;

        run_matrix_test;

        --------------------------------------------------------------------
        -- TC03: Negative operands
        --------------------------------------------------------------------

        start_test("TC03 - Signed matrix multiplication");

        for i in 0 to M - 1 loop

            for k in 0 to N - 1 loop

                matrix_a(i, k) :=
                    -((i + k) mod MAX_DATA + 1);

            end loop;

        end loop;

        run_matrix_test;

        --------------------------------------------------------------------
        -- TC04: Zero matrix
        --------------------------------------------------------------------

        start_test("TC04 - Zero matrix multiplication");

        matrix_a := (others => (others => 0));

        run_matrix_test;

        --------------------------------------------------------------------
        -- TC05: Maximum signed accumulation
        --------------------------------------------------------------------

        start_test("TC05 - Maximum signed accumulation");

        matrix_a := (others => (others => MIN_DATA));
        matrix_b := (others => (others => MIN_DATA));

        run_matrix_test;

        --------------------------------------------------------------------
        -- TC06: Minimum signed accumulation
        --------------------------------------------------------------------

        start_test("TC06 - Minimum signed accumulation");

        matrix_a := (others => (others => MIN_DATA));
        matrix_b := (others => (others => MAX_DATA));

        run_matrix_test;

        --------------------------------------------------------------------
        -- TC07: Deterministic reference model comparison
        --------------------------------------------------------------------

        start_test("TC07 - Reference model comparison");

        for trial in 0 to 4 loop

            generate_matrices(trial + 1);

            run_matrix_test;

        end loop;

        --------------------------------------------------------------------
        -- TC08: Start held high
        --
        -- Controller must complete only one operation.
        --------------------------------------------------------------------

        start_test("TC08 - Start held high");

        generate_matrices(10);

        run_matrix_test(
            hold_start => true
        );

        --------------------------------------------------------------------
        -- TC09: Additional start request while busy
        --
        -- The new start request must be ignored.
        --------------------------------------------------------------------

        start_test("TC09 - Start while busy");

        generate_matrices(11);

        run_matrix_test(
            inject_start => true
        );

        --------------------------------------------------------------------
        -- TC10: Reset during execution and recovery
        --------------------------------------------------------------------

        start_test("TC10 - Reset and recovery");

        generate_matrices(12);

        prepare_matrices;

        clear_monitor;

        wait until falling_edge(clk_i);

        start <= '1';

        wait until rising_edge(clk_i);
        wait for 1 ns;

        check(
            busy = '1',
            "Controller did not start before reset test"
        );

        wait until falling_edge(clk_i);

        start <= '0';

        -- Allow the controller to clear the PEs.

        wait until rising_edge(clk_i);
        wait for 1 ns;

        check(
            busy = '1',
            "Controller unexpectedly completed before reset"
        );

        -- Abort the current operation.

        reset_system;

        for idle_cycle in 0 to 3 loop

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                busy = '0' and done = '0',
                "Unexpected execution after reset"
            );

            check(
                c_wr_en = '0',
                "Unexpected result write after reset"
            );

        end loop;

        -- The input memories retain their loaded contents.
        -- Restart without reloading matrices A and B.

        execute;

        verify_matrix_c;

        --------------------------------------------------------------------
        -- Final test summary
        --------------------------------------------------------------------

        report "========================================"
            severity note;

        report "Configuration: " & config_name
            severity note;

        report "Test cases : " &
            integer'image(test_count)
            severity note;

        report "Checks     : " &
            integer'image(check_count)
            severity note;

        report "Passed     : " &
            integer'image(check_count - fail_count)
            severity note;

        report "Failed     : " &
            integer'image(fail_count)
            severity note;

        report "Monitor failures: " &
            integer'image(monitor_fail_count)
            severity note;

        report "Baseline cycles: " &
            integer'image(baseline_cycles)
            severity note;

        report "========================================"
            severity note;

        assert fail_count = 0 and
               monitor_fail_count = 0
            report "CONTROLLER CONFIGURATION FAILED: " &
                config_name
            severity failure;

        report "[PASS] Configuration: " &
            config_name
            severity note;

        done_o <= '1';

        wait;

    end process stim_proc;

end architecture sim;


--------------------------------------------------------------------------------
-- Main testbench
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

use work.tpu_pkg.all;

entity tb_tpu_controller is
end entity tb_tpu_controller;


architecture sim of tb_tpu_controller is

    ------------------------------------------------------------------------
    -- Testbench configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;
    constant TIMEOUT    : time := 90 us;

    constant NUM_CONFIGS : positive := 8;

    ------------------------------------------------------------------------
    -- Controller test configurations
    ------------------------------------------------------------------------

    type positive_array_t is array (
        natural range <>
    ) of positive;

    constant M_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 4, 3, 3, 3, 2, 1, 4);

    constant N_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 4, 7, 7, 7, 5, 2, 4);

    constant P_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 4, 5, 5, 5, 3, 1, 4);

    constant DSP_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 4, 10, 8, 8, 6, 8, 4);

    constant PE_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 2, 2, 4, 4, 3, 4, 2);

    constant BANK_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 4, 10, 8, 1, 3, 8, 8);

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal clk : std_logic := '0';

    signal test_done :
        std_logic_vector(NUM_CONFIGS - 1 downto 0) :=
        (others => '0');

    signal sim_done : boolean := false;

begin

    ------------------------------------------------------------------------
    -- Generate controller test instances
    ------------------------------------------------------------------------

    gen_tests : for i in 0 to NUM_CONFIGS - 1 generate

        test_inst : entity work.tpu_controller_test
            generic map (
                M           => M_CONFIGS(i),
                N           => N_CONFIGS(i),
                P           => P_CONFIGS(i),

                DATA_WIDTH  => 8,

                DSP_COUNT   => DSP_CONFIGS(i),
                PARALLELISM => PE_CONFIGS(i),
                NUM_BANKS   => BANK_CONFIGS(i),

                MEM_STYLE   => DEFAULT_MEM_STYLE
            )
            port map (
                clk_i  => clk,
                done_o => test_done(i)
            );

    end generate gen_tests;

    ------------------------------------------------------------------------
    -- Clock generation
    ------------------------------------------------------------------------

    clk_proc : process
    begin

        while not sim_done loop

            clk <= '0';

            wait for CLK_PERIOD / 2;

            clk <= '1';

            wait for CLK_PERIOD / 2;

        end loop;

        clk <= '0';

        wait;

    end process clk_proc;

    ------------------------------------------------------------------------
    -- Simulation supervisor
    ------------------------------------------------------------------------

    supervisor_proc : process
    begin

        wait until test_done =
            (test_done'range => '1')
            for TIMEOUT;

        assert test_done =
            (test_done'range => '1')
            report "CONTROLLER TESTBENCH TIMEOUT"
            severity failure;

        report "========================================"
            severity note;

        report "All controller configurations passed"
            severity note;

        report "Configurations tested: " &
            integer'image(NUM_CONFIGS)
            severity note;

        report "Total test cases: " &
            integer'image(NUM_CONFIGS * 10)
            severity note;

        report "========================================"
            severity note;

        report "ALL TPU CONTROLLER TESTS PASSED"
            severity note;

        sim_done <= true;

        wait;

    end process supervisor_proc;

end architecture sim;
