
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_TPU_top.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable end-to-end self-checking testbench for easy_TPU.
--   Verifies matrix loading, automatic B address transposition,
--   autonomous computation, result readback, host access protection,
--   execution control and reset recovery using an independent
--   mathematical reference model.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_top_test is
    generic (
        M : positive := DEFAULT_M;
        N : positive := DEFAULT_N;
        P : positive := DEFAULT_P;

        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

        DSP_COUNT   : positive := DEFAULT_DSP_COUNT;
        PARALLELISM : positive := DEFAULT_PARALLELISM;
        NUM_BANKS   : positive := DSP_COUNT;

        A_MEM_STYLE : string := DEFAULT_MEM_STYLE;
        B_MEM_STYLE : string := DEFAULT_MEM_STYLE;
        C_MEM_STYLE : string := DEFAULT_MEM_STYLE
    );
    port (
        clk_i  : in  std_logic;
        done_o : out std_logic := '0'
    );
end entity tpu_top_test;


architecture sim of tpu_top_test is

    ------------------------------------------------------------------------
    -- Test configuration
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

    constant ACC_WIDTH : positive :=
        accumulator_width(DATA_WIDTH, N);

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

    constant MACS_PER_PE : positive :=
        DSP_COUNT / PARALLELISM;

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
    -- Execution control
    ------------------------------------------------------------------------

    signal rst   : std_logic := '0';
    signal start : std_logic := '0';

    signal busy : std_logic;
    signal done : std_logic;

    signal cycle_count : unsigned(31 downto 0);

    ------------------------------------------------------------------------
    -- Matrix A loading interface
    ------------------------------------------------------------------------

    signal a_wr_en : std_logic := '0';

    signal a_wr_addr :
        unsigned(A_ADDR_WIDTH - 1 downto 0) :=
        (others => '0');

    signal a_wr_data :
        std_logic_vector(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    ------------------------------------------------------------------------
    -- Matrix B loading interface
    ------------------------------------------------------------------------

    signal b_wr_en : std_logic := '0';

    signal b_wr_addr :
        unsigned(B_ADDR_WIDTH - 1 downto 0) :=
        (others => '0');

    signal b_wr_data :
        std_logic_vector(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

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

    signal observed_cycles : natural := 0;
    signal observed_done   : natural := 0;

    signal monitor_clear : std_logic := '0';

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

    function max_value(
        a : positive;
        b : positive
    ) return positive is
    begin

        if a > b then
            return a;
        else
            return b;
        end if;

    end function max_value;

    ------------------------------------------------------------------------
    -- Convert signed integer into input data
    ------------------------------------------------------------------------

    function to_data(
        value : integer
    ) return std_logic_vector is
    begin

        return std_logic_vector(
            to_signed(value, DATA_WIDTH)
        );

    end function to_data;

begin

    ------------------------------------------------------------------------
    -- Device under test
    ------------------------------------------------------------------------

    dut : entity work.TPU_top
        generic map (
            M           => M,
            N           => N,
            P           => P,

            DATA_WIDTH  => DATA_WIDTH,
            ACC_WIDTH   => ACC_WIDTH,

            DSP_COUNT   => DSP_COUNT,
            PARALLELISM => PARALLELISM,
            NUM_BANKS   => NUM_BANKS,

            A_MEM_STYLE => A_MEM_STYLE,
            B_MEM_STYLE => B_MEM_STYLE,
            C_MEM_STYLE => C_MEM_STYLE
        )
        port map (
            clk_i => clk_i,
            rst_i => rst,

            start_i => start,
            busy_o  => busy,
            done_o  => done,

            cycle_count_o => cycle_count,

            a_wr_en_i   => a_wr_en,
            a_wr_addr_i => a_wr_addr,
            a_wr_data_i => a_wr_data,

            b_wr_en_i   => b_wr_en,
            b_wr_addr_i => b_wr_addr,
            b_wr_data_i => b_wr_data,

            c_rd_en_i   => c_rd_en,
            c_rd_addr_i => c_rd_addr,
            c_rd_data_o => c_rd_data
        );

    ------------------------------------------------------------------------
    -- Independent execution monitor
    ------------------------------------------------------------------------

    monitor_proc : process(clk_i)
    begin

        if rising_edge(clk_i) then

            if rst = '1' or monitor_clear = '1' then

                observed_cycles <= 0;
                observed_done   <= 0;

            else

                if busy = '1' then

                    observed_cycles <= observed_cycles + 1;

                end if;

                if done = '1' then

                    observed_done <= observed_done + 1;

                end if;

            end if;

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

        variable execution_count : natural := 0;

        --------------------------------------------------------------------
        -- Mathematical reference matrices
        --------------------------------------------------------------------

        variable matrix_a : matrix_a_t;
        variable matrix_b : matrix_b_t;

        variable matrix_c_ref : matrix_c_t;

        --------------------------------------------------------------------
        -- Performance measurements
        --------------------------------------------------------------------

        variable baseline_cycles : natural := 0;
        variable measured_cycles : natural := 0;

        --------------------------------------------------------------------
        -- Temporary readback values
        --------------------------------------------------------------------

        variable previous_read_data :
            std_logic_vector(ACC_WIDTH - 1 downto 0);

        variable saved_cycles : unsigned(31 downto 0);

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
        -- Disable host memory operations
        --------------------------------------------------------------------

        procedure disable_host_access is
        begin

            a_wr_en <= '0';
            b_wr_en <= '0';
            c_rd_en <= '0';

        end procedure disable_host_access;

        --------------------------------------------------------------------
        -- Reset the accelerator
        --------------------------------------------------------------------

        procedure reset_system is
        begin

            wait until falling_edge(clk_i);

            rst   <= '1';
            start <= '0';

            disable_host_access;

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(busy = '0', "Busy active after reset");
            check(done = '0', "Done active after reset");

            check(
                cycle_count = to_unsigned(0, 32),
                "Cycle counter not cleared by reset"
            );

            wait until falling_edge(clk_i);

            rst <= '0';

            wait until rising_edge(clk_i);
            wait for 1 ns;

        end procedure reset_system;

        --------------------------------------------------------------------
        -- Clear independent execution counters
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
        -- Load both matrices simultaneously
        --
        -- Both external interfaces use row-major addresses.
        -- Matrix B transposition is performed by TPU_top.
        --------------------------------------------------------------------

        procedure load_matrices is
        begin

            check(
                busy = '0' and done = '0',
                "Accelerator not ready for matrix loading"
            );

            for address in
                0 to max_value(A_DEPTH, B_DEPTH) - 1
            loop

                wait until falling_edge(clk_i);

                ------------------------------------------------------------
                -- Matrix A
                ------------------------------------------------------------

                if address < A_DEPTH then

                    a_wr_en <= '1';

                    a_wr_addr <= to_unsigned(
                        address,
                        A_ADDR_WIDTH
                    );

                    a_wr_data <= to_data(
                        matrix_a(
                            address / N,
                            address mod N
                        )
                    );

                else

                    a_wr_en <= '0';

                end if;

                ------------------------------------------------------------
                -- Matrix B
                ------------------------------------------------------------

                if address < B_DEPTH then

                    b_wr_en <= '1';

                    b_wr_addr <= to_unsigned(
                        address,
                        B_ADDR_WIDTH
                    );

                    b_wr_data <= to_data(
                        matrix_b(
                            address / P,
                            address mod P
                        )
                    );

                else

                    b_wr_en <= '0';

                end if;

                wait until rising_edge(clk_i);

            end loop;

            wait until falling_edge(clk_i);

            disable_host_access;

        end procedure load_matrices;

        --------------------------------------------------------------------
        -- Independent mathematical reference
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

        --------------------------------------------------------------------
        -- Read one element of matrix C
        --------------------------------------------------------------------

        procedure read_result(
            constant address : in natural
        ) is
        begin

            assert address < C_DEPTH
                report "Invalid testbench result address"
                severity failure;

            wait until falling_edge(clk_i);

            c_rd_en <= '1';

            c_rd_addr <= to_unsigned(
                address,
                C_ADDR_WIDTH
            );

            wait until rising_edge(clk_i);
            wait for 1 ns;

        end procedure read_result;

        --------------------------------------------------------------------
        -- Verify complete result matrix
        --------------------------------------------------------------------

        procedure verify_matrix_c is
        begin

            for i in 0 to M - 1 loop

                for j in 0 to P - 1 loop

                    read_result(i * P + j);

                    check(
                        not is_x(c_rd_data),
                        "Undefined result data"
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

                end loop;

            end loop;

            wait until falling_edge(clk_i);

            c_rd_en <= '0';

        end procedure verify_matrix_c;

        --------------------------------------------------------------------
        -- Verify execution performance
        --------------------------------------------------------------------

        procedure check_performance is
        begin

            measured_cycles := to_integer(cycle_count);

            check(
                measured_cycles = observed_cycles,
                "Cycle counter differs from observed busy cycles"
            );

            check(
                measured_cycles >= MIN_CYCLES,
                "Execution below theoretical minimum"
            );

            check(
                measured_cycles <= MAX_CYCLES,
                "Execution above theoretical maximum"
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
                " | MAC operations=" &
                integer'image(M * N * P)
                severity note;

        end procedure check_performance;

        --------------------------------------------------------------------
        -- Start and execute matrix multiplication
        --
        -- Optional protocol stress tests:
        --
        -- hold_start:
        --   Keep start asserted throughout execution.
        --
        -- inject_start:
        --   Generate an additional start edge while busy.
        --
        -- inject_write:
        --   Attempt to corrupt input matrices while busy.
        --
        -- inject_read:
        --   Attempt to read matrix C while busy.
        --------------------------------------------------------------------

        procedure execute(
            constant hold_start   : in boolean := false;
            constant inject_start : in boolean := false;
            constant inject_write : in boolean := false;
            constant inject_read  : in boolean := false
        ) is

            variable retained_data :
                std_logic_vector(ACC_WIDTH - 1 downto 0);

            variable final_cycles :
                unsigned(31 downto 0);

        begin

            check(
                busy = '0' and done = '0',
                "Accelerator not ready"
            );

            clear_monitor;

            ------------------------------------------------------------
            -- Start execution
            ------------------------------------------------------------

            wait until falling_edge(clk_i);

            disable_host_access;

            start <= '1';

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                busy = '1',
                "Start request not accepted"
            );

            ------------------------------------------------------------
            -- Prepare protocol stress operations
            ------------------------------------------------------------

            wait until falling_edge(clk_i);

            if not hold_start then

                start <= '0';

            end if;

            retained_data := c_rd_data;

            ------------------------------------------------------------
            -- Attempt writes while busy
            ------------------------------------------------------------

            if inject_write then

                check(
                    busy = '1',
                    "Accelerator not busy before write test"
                );

                a_wr_en <= '1';
                b_wr_en <= '1';

                a_wr_addr <= (others => '0');
                b_wr_addr <= (others => '0');

                -- Guaranteed different from original data.

                a_wr_data <= to_data(
                    -1 - matrix_a(0, 0)
                );

                b_wr_data <= to_data(
                    -1 - matrix_b(0, 0)
                );

            end if;

            ------------------------------------------------------------
            -- Attempt result read while busy
            ------------------------------------------------------------

            if inject_read then

                check(
                    busy = '1',
                    "Accelerator not busy before read test"
                );

                c_rd_en <= '1';

                c_rd_addr <= to_unsigned(
                    C_DEPTH - 1,
                    C_ADDR_WIDTH
                );

            end if;

            ------------------------------------------------------------
            -- Sample attempted host accesses
            ------------------------------------------------------------

            wait until rising_edge(clk_i);
            wait for 1 ns;

            if inject_read then

                check(
                    c_rd_data = retained_data,
                    "Result output changed during blocked read"
                );

            end if;

            wait until falling_edge(clk_i);

            disable_host_access;

            ------------------------------------------------------------
            -- Additional start request during busy
            ------------------------------------------------------------

            if inject_start then

                check(
                    busy = '1',
                    "Accelerator not busy before extra start"
                );

                start <= '1';

                wait until rising_edge(clk_i);
                wait for 1 ns;

                wait until falling_edge(clk_i);

                start <= '0';

            end if;

            ------------------------------------------------------------
            -- Wait for completion
            ------------------------------------------------------------

            if done /= '1' then

                wait until done = '1' for EXEC_TIMEOUT;

            end if;

            assert done = '1'
                report "TPU EXECUTION TIMEOUT: " &
                    config_name
                severity failure;

            wait for 1 ns;

            execution_count := execution_count + 1;

            check(
                busy = '0',
                "Busy remains active after completion"
            );

            check_performance;

            final_cycles := cycle_count;

            ------------------------------------------------------------
            -- Verify one-cycle done pulse
            ------------------------------------------------------------

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                done = '0',
                "Done pulse longer than one cycle"
            );

            check(
                observed_done = 1,
                "Incorrect number of completion pulses"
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
                    cycle_count = final_cycles,
                    "Cycle counter changed while idle"
                );

                check(
                    observed_done = 1,
                    "Additional completion detected"
                );

            end loop;

            wait until falling_edge(clk_i);

            start <= '0';

            wait until rising_edge(clk_i);
            wait for 1 ns;

        end procedure execute;

        --------------------------------------------------------------------
        -- Load, execute and verify a matrix multiplication
        --------------------------------------------------------------------

        procedure run_matrix_test(
            constant hold_start   : in boolean := false;
            constant inject_start : in boolean := false;
            constant inject_write : in boolean := false;
            constant inject_read  : in boolean := false
        ) is
        begin

            compute_reference;

            load_matrices;

            execute(
                hold_start   => hold_start,
                inject_start => inject_start,
                inject_write => inject_write,
                inject_read  => inject_read
            );

            verify_matrix_c;

        end procedure run_matrix_test;

    begin

        report "========================================"
            severity note;

        report "Starting TPU top-level tests: " &
            config_name
            severity note;

        report "Memory styles: A=" &
            A_MEM_STYLE &
            " B=" & B_MEM_STYLE &
            " C=" & C_MEM_STYLE
            severity note;

        --------------------------------------------------------------------
        -- TC01: Initial reset
        --------------------------------------------------------------------

        start_test("TC01 - Initial reset");

        reset_system;

        --------------------------------------------------------------------
        -- TC02: Simultaneous row-major matrix loading
        --
        -- Distinct matrix values help detect B transposition errors.
        --------------------------------------------------------------------

        start_test("TC02 - Simultaneous matrix loading");

        for i in 0 to M - 1 loop

            for k in 0 to N - 1 loop

                matrix_a(i, k) :=
                    (i * 3 + k + 1) mod MAX_DATA + 1;

            end loop;

        end loop;

        for k in 0 to N - 1 loop

            for j in 0 to P - 1 loop

                matrix_b(k, j) :=
                    (k * 7 + j * 3 + 1) mod MAX_DATA + 1;

            end loop;

        end loop;

        run_matrix_test;

        --------------------------------------------------------------------
        -- TC03: Signed matrix multiplication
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
        -- TC04: Zero matrix multiplication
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
        -- TC08: Repeated execution without reloading matrices
        --------------------------------------------------------------------

        start_test("TC08 - Repeated execution");

        execute;

        verify_matrix_c;

        --------------------------------------------------------------------
        -- TC09: Start held high
        --------------------------------------------------------------------

        start_test("TC09 - Start held high");

        generate_matrices(10);

        run_matrix_test(
            hold_start => true
        );

        --------------------------------------------------------------------
        -- TC10: Additional start request while busy
        --------------------------------------------------------------------

        start_test("TC10 - Start while busy");

        generate_matrices(11);

        run_matrix_test(
            inject_start => true
        );

        --------------------------------------------------------------------
        -- TC11: Input memory write protection
        --------------------------------------------------------------------

        start_test("TC11 - Write protection while busy");

        -- Use known nonzero values so corruption is observable.

        matrix_a := (others => (others => 2));
        matrix_b := (others => (others => 3));

        run_matrix_test(
            inject_write => true
        );

        -- Execute again without reloading input memories.
        -- This detects persistent corruption.

        execute;

        verify_matrix_c;

        --------------------------------------------------------------------
        -- TC12: Result memory read protection
        --------------------------------------------------------------------

        start_test("TC12 - Read protection while busy");

        -- Create a result matrix with distinct first and last values
        -- whenever the matrix contains more than one element.

        for i in 0 to M - 1 loop

            for k in 0 to N - 1 loop

                matrix_a(i, k) := i + 1;

            end loop;

        end loop;

        for k in 0 to N - 1 loop

            for j in 0 to P - 1 loop

                matrix_b(k, j) := j + 1;

            end loop;

        end loop;

        run_matrix_test;

        -- Prime the registered output with the first result.

        read_result(0);

        wait until falling_edge(clk_i);

        c_rd_en <= '0';

        if C_DEPTH > 1 then

            check(
                matrix_c_ref(0, 0) /=
                matrix_c_ref(M - 1, P - 1),
                "Read protection stimulus is not discriminating"
            );

            execute(
                inject_read => true
            );

        else

            report "[INFO] Single-element C: read protection " &
                "cannot be distinguished by output value"
                severity note;

            execute;

        end if;

        verify_matrix_c;

        --------------------------------------------------------------------
        -- TC13: Reset during execution and recovery
        --------------------------------------------------------------------

        start_test("TC13 - Reset and recovery");

        generate_matrices(12);

        compute_reference;

        load_matrices;

        clear_monitor;

        wait until falling_edge(clk_i);

        start <= '1';

        wait until rising_edge(clk_i);
        wait for 1 ns;

        check(
            busy = '1',
            "Accelerator did not start before reset"
        );

        wait until falling_edge(clk_i);

        start <= '0';

        wait until rising_edge(clk_i);
        wait for 1 ns;

        check(
            busy = '1',
            "Unexpected completion before reset"
        );

        -- Abort computation.

        reset_system;

        for idle_cycle in 0 to 3 loop

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                busy = '0' and done = '0',
                "Unexpected execution after reset"
            );

        end loop;

        -- Restart without reloading A and B.

        execute;

        verify_matrix_c;

        --------------------------------------------------------------------
        -- TC14: Host memory protection during reset
        --------------------------------------------------------------------

        start_test("TC14 - Memory protection during reset");

        matrix_a := (others => (others => 2));
        matrix_b := (others => (others => 3));

        run_matrix_test;

        read_result(0);

        previous_read_data := c_rd_data;

        wait until falling_edge(clk_i);

        rst   <= '1';
        start <= '0';

        ------------------------------------------------------------
        -- Attempt to corrupt both input matrices during reset.
        ------------------------------------------------------------

        a_wr_en <= '1';
        b_wr_en <= '1';

        a_wr_addr <= (others => '0');
        b_wr_addr <= (others => '0');

        a_wr_data <= to_data(MAX_DATA);
        b_wr_data <= to_data(MIN_DATA);

        ------------------------------------------------------------
        -- Attempt a result read during reset.
        ------------------------------------------------------------

        c_rd_en <= '1';

        c_rd_addr <= to_unsigned(
            C_DEPTH - 1,
            C_ADDR_WIDTH
        );

        wait until rising_edge(clk_i);
        wait for 1 ns;

        check(
            busy = '0' and done = '0',
            "Invalid execution status during reset"
        );

        check(
            cycle_count = to_unsigned(0, 32),
            "Cycle counter not cleared during reset"
        );

        check(
            c_rd_data = previous_read_data,
            "Result output changed during reset"
        );

        wait until falling_edge(clk_i);

        disable_host_access;

        rst <= '0';

        wait until rising_edge(clk_i);
        wait for 1 ns;

        -- The original input data must remain unchanged.

        execute;

        verify_matrix_c;

        --------------------------------------------------------------------
        -- TC15: Synchronous result read and output retention
        --------------------------------------------------------------------

        start_test("TC15 - Synchronous result read");

        for i in 0 to M - 1 loop

            for k in 0 to N - 1 loop

                matrix_a(i, k) := i + 1;

            end loop;

        end loop;

        for k in 0 to N - 1 loop

            for j in 0 to P - 1 loop

                matrix_b(k, j) := j + 1;

            end loop;

        end loop;

        run_matrix_test;

        read_result(0);

        previous_read_data := c_rd_data;

        ------------------------------------------------------------
        -- Change read address before the active clock edge.
        ------------------------------------------------------------

        wait until falling_edge(clk_i);

        c_rd_en <= '1';

        c_rd_addr <= to_unsigned(
            C_DEPTH - 1,
            C_ADDR_WIDTH
        );

        wait for 1 ns;

        check(
            c_rd_data = previous_read_data,
            "Asynchronous result read detected"
        );

        ------------------------------------------------------------
        -- Verify output after the active clock edge.
        ------------------------------------------------------------

        wait until rising_edge(clk_i);
        wait for 1 ns;

        check(
            c_rd_data = std_logic_vector(
                to_signed(
                    matrix_c_ref(M - 1, P - 1),
                    ACC_WIDTH
                )
            ),
            "Incorrect synchronous read result"
        );

        previous_read_data := c_rd_data;
        saved_cycles := cycle_count;

        ------------------------------------------------------------
        -- Disable read enable and modify the address.
        ------------------------------------------------------------

        wait until falling_edge(clk_i);

        c_rd_en   <= '0';
        c_rd_addr <= (others => '0');

        for idle_cycle in 0 to 4 loop

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check(
                c_rd_data = previous_read_data,
                "Result output did not retain its value"
            );

            check(
                cycle_count = saved_cycles,
                "Cycle count changed during result readback"
            );

        end loop;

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

        report "Executions : " &
            integer'image(execution_count)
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

        report "Baseline cycles: " &
            integer'image(baseline_cycles)
            severity note;

        report "========================================"
            severity note;

        assert fail_count = 0
            report "TPU TOP CONFIGURATION FAILED: " &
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

entity tb_TPU_top is
end entity tb_TPU_top;


architecture sim of tb_TPU_top is

    ------------------------------------------------------------------------
    -- Simulation configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;
    constant TIMEOUT    : time := 90 us;

    constant NUM_CONFIGS : positive := 8;

    ------------------------------------------------------------------------
    -- TPU configurations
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
    -- Memory style selection
    ------------------------------------------------------------------------

    function get_mem_style(
        index : natural
    ) return string is
    begin

        case index mod 4 is

            when 0 =>
                return DEFAULT_MEM_STYLE;

            when 1 =>
                return "block";

            when 2 =>
                return "distributed";

            when others =>
                return "registers";

        end case;

    end function get_mem_style;

    ------------------------------------------------------------------------
    -- Simulation signals
    ------------------------------------------------------------------------

    signal clk : std_logic := '0';

    signal test_done :
        std_logic_vector(NUM_CONFIGS - 1 downto 0) :=
        (others => '0');

    signal sim_done : boolean := false;

begin

    ------------------------------------------------------------------------
    -- Generate test configurations
    ------------------------------------------------------------------------

    gen_tests : for i in 0 to NUM_CONFIGS - 1 generate

        test_inst : entity work.tpu_top_test
            generic map (
                M           => M_CONFIGS(i),
                N           => N_CONFIGS(i),
                P           => P_CONFIGS(i),

                DATA_WIDTH  => 8,

                DSP_COUNT   => DSP_CONFIGS(i),
                PARALLELISM => PE_CONFIGS(i),
                NUM_BANKS   => BANK_CONFIGS(i),

                A_MEM_STYLE => get_mem_style(i),
                B_MEM_STYLE => get_mem_style(i + 1),
                C_MEM_STYLE => get_mem_style(i + 2)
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
            report "TPU TOP TESTBENCH TIMEOUT"
            severity failure;

        report "========================================"
            severity note;

        report "All TPU top-level configurations passed"
            severity note;

        report "Configurations tested: " &
            integer'image(NUM_CONFIGS)
            severity note;

        report "Total test cases: " &
            integer'image(NUM_CONFIGS * 15)
            severity note;

        report "========================================"
            severity note;

        report "ALL TPU TOP TESTS PASSED"
            severity note;

        sim_done <= true;

        wait;

    end process supervisor_proc;

end architecture sim;
