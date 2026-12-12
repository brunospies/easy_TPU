
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_compute_array.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable self-checking testbench for the TPU compute array.
--   Verifies multiple DSP and parallelism configurations, independent
--   PE control, lane masking, accumulation, arithmetic boundaries
--   and complete matrix multiplication.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_compute_array_test is
    generic (
        DATA_WIDTH  : positive := 8;
        DSP_COUNT   : positive := 4;
        PARALLELISM : positive := 2;
        DOT_LENGTH  : positive := 13
    );
    port (
        clk_i  : in  std_logic;
        done_o : out std_logic := '0'
    );
end entity tpu_compute_array_test;


architecture sim of tpu_compute_array_test is

    ------------------------------------------------------------------------
    -- Test configuration
    ------------------------------------------------------------------------

    constant MACS_PER_PE : positive :=
        DSP_COUNT / PARALLELISM;

    constant ACC_WIDTH : positive :=
        accumulator_width(DATA_WIDTH, DOT_LENGTH);

    constant MAX_DATA : integer :=
        2**(DATA_WIDTH - 1) - 1;

    constant MIN_DATA : integer :=
        -2**(DATA_WIDTH - 1);

    constant NUM_TRIALS : positive := 20;

    ------------------------------------------------------------------------
    -- Matrix multiplication configuration
    ------------------------------------------------------------------------

    constant TEST_M : positive := 3;
    constant TEST_N : positive := 7;
    constant TEST_P : positive := 5;

    constant NUM_RESULTS : positive :=
        TEST_M * TEST_P;

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    type integer_array_t is array (
        natural range <>
    ) of integer;

    type matrix_t is array (
        natural range <>,
        natural range <>
    ) of integer;

    subtype operand_array_t is
        integer_array_t(0 to DSP_COUNT - 1);

    subtype result_array_t is
        integer_array_t(0 to PARALLELISM - 1);

    subtype pe_mask_t is
        std_logic_vector(PARALLELISM - 1 downto 0);

    subtype lane_mask_t is
        std_logic_vector(DSP_COUNT - 1 downto 0);

    subtype packed_data_t is
        std_logic_vector(
            DSP_COUNT * DATA_WIDTH - 1 downto 0
        );

    subtype packed_result_t is
        std_logic_vector(
            PARALLELISM * ACC_WIDTH - 1 downto 0
        );

    ------------------------------------------------------------------------
    -- Default control values
    ------------------------------------------------------------------------

    constant ALL_PES : pe_mask_t :=
        (others => '1');

    constant NO_PES : pe_mask_t :=
        (others => '0');

    constant ALL_LANES : lane_mask_t :=
        (others => '1');

    constant NO_LANES : lane_mask_t :=
        (others => '0');

    constant ZERO_OPERANDS : operand_array_t :=
        (others => 0);

    ------------------------------------------------------------------------
    -- DUT signals
    ------------------------------------------------------------------------

    signal rst : std_logic := '0';
    signal en  : std_logic := '0';

    signal pe_en : pe_mask_t :=
        (others => '0');

    signal pe_clear : pe_mask_t :=
        (others => '0');

    signal lane_en : lane_mask_t :=
        (others => '0');

    signal a : packed_data_t :=
        (others => '0');

    signal b : packed_data_t :=
        (others => '0');

    signal result_bus : packed_result_t;

    ------------------------------------------------------------------------
    -- Test configuration identifier
    ------------------------------------------------------------------------

    function config_name return string is
    begin

        return "DSP=" & integer'image(DSP_COUNT) &
               " PE=" & integer'image(PARALLELISM);

    end function config_name;

    ------------------------------------------------------------------------
    -- Pack operands into the input bus
    ------------------------------------------------------------------------

    function pack_operands (
        operands : operand_array_t
    ) return packed_data_t is

        variable packed_value : packed_data_t :=
            (others => '0');

    begin

        for i in 0 to DSP_COUNT - 1 loop

            packed_value(
                (i + 1) * DATA_WIDTH - 1
                downto i * DATA_WIDTH
            ) := std_logic_vector(
                to_signed(operands(i), DATA_WIDTH)
            );

        end loop;

        return packed_value;

    end function pack_operands;

begin

    ------------------------------------------------------------------------
    -- Configuration validation
    ------------------------------------------------------------------------

    assert DSP_COUNT mod PARALLELISM = 0
        report "Invalid test configuration"
        severity failure;

    assert DOT_LENGTH >= TEST_N
        report "DOT_LENGTH must cover the matrix test"
        severity failure;

    ------------------------------------------------------------------------
    -- Device under test
    ------------------------------------------------------------------------

    dut : entity work.tpu_compute_array
        generic map (
            DATA_WIDTH  => DATA_WIDTH,
            ACC_WIDTH   => ACC_WIDTH,
            DSP_COUNT   => DSP_COUNT,
            PARALLELISM => PARALLELISM
        )
        port map (
            clk_i      => clk_i,
            rst_i      => rst,
            en_i       => en,
            pe_en_i    => pe_en,
            pe_clear_i => pe_clear,
            lane_en_i  => lane_en,
            a_i        => a,
            b_i        => b,
            result_o   => result_bus
        );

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
        -- Mathematical reference model
        --------------------------------------------------------------------

        variable expected_results : result_array_t :=
            (others => 0);

        variable vector_a : operand_array_t :=
            (others => 0);

        variable vector_b : operand_array_t :=
            (others => 0);

        variable active_pes : pe_mask_t :=
            (others => '0');

        variable clear_pes : pe_mask_t :=
            (others => '0');

        variable active_lanes : lane_mask_t :=
            (others => '0');

        --------------------------------------------------------------------
        -- Matrix multiplication variables
        --------------------------------------------------------------------

        variable matrix_a :
            matrix_t(0 to TEST_M - 1, 0 to TEST_N - 1);

        variable matrix_b :
            matrix_t(0 to TEST_N - 1, 0 to TEST_P - 1);

        variable matrix_c_ref :
            matrix_t(0 to TEST_M - 1, 0 to TEST_P - 1);

        variable matrix_c_dut :
            matrix_t(0 to TEST_M - 1, 0 to TEST_P - 1);

        variable row_index    : natural;
        variable col_index    : natural;
        variable k_index      : natural;
        variable lane_index   : natural;
        variable result_index : natural;

        --------------------------------------------------------------------
        -- Start a new test case
        --------------------------------------------------------------------

        procedure start_test (
            constant test_name : in string
        ) is
        begin

            test_count := test_count + 1;

            report "[TEST] " & config_name &
                " | " & test_name
                severity note;

        end procedure start_test;

        --------------------------------------------------------------------
        -- Compare every PE with the reference model
        --------------------------------------------------------------------

        procedure check_results is

            variable actual_result :
                signed(ACC_WIDTH - 1 downto 0);

        begin

            for pe in 0 to PARALLELISM - 1 loop

                actual_result := signed(
                    result_bus(
                        (pe + 1) * ACC_WIDTH - 1
                        downto pe * ACC_WIDTH
                    )
                );

                check_count := check_count + 1;

                if actual_result /=
                    to_signed(
                        expected_results(pe),
                        ACC_WIDTH
                    )
                then

                    fail_count := fail_count + 1;

                    assert false
                        report "[FAIL] " & config_name &
                            " | PE " & integer'image(pe) &
                            " | Expected: " &
                            integer'image(expected_results(pe)) &
                            " | Received: 0x" &
                            to_hstring(
                                std_logic_vector(actual_result)
                            )
                        severity error;

                end if;

            end loop;

        end procedure check_results;

        --------------------------------------------------------------------
        -- Apply inputs and update mathematical reference model
        --------------------------------------------------------------------

        procedure apply_cycle (
            constant a_values : in operand_array_t :=
                ZERO_OPERANDS;

            constant b_values : in operand_array_t :=
                ZERO_OPERANDS;

            constant pes : in pe_mask_t :=
                ALL_PES;

            constant lanes : in lane_mask_t :=
                ALL_LANES;

            constant clears : in pe_mask_t :=
                NO_PES;

            constant en_val  : in std_logic := '1';
            constant rst_val : in std_logic := '0'
        ) is

            variable index : natural;

        begin

            wait until falling_edge(clk_i);

            a        <= pack_operands(a_values);
            b        <= pack_operands(b_values);

            pe_en    <= pes;
            lane_en  <= lanes;
            pe_clear <= clears;

            en       <= en_val;
            rst      <= rst_val;

            ----------------------------------------------------------------
            -- Independent reference model
            ----------------------------------------------------------------

            for pe in 0 to PARALLELISM - 1 loop

                if rst_val = '1' or clears(pe) = '1' then

                    expected_results(pe) := 0;

                elsif en_val = '1' and pes(pe) = '1' then

                    for lane in 0 to MACS_PER_PE - 1 loop

                        index := pe * MACS_PER_PE + lane;

                        if lanes(index) = '1' then

                            expected_results(pe) :=
                                expected_results(pe) +
                                a_values(index) *
                                b_values(index);

                        end if;

                    end loop;

                end if;

            end loop;

            wait until rising_edge(clk_i);
            wait for 1 ns;

            check_results;

        end procedure apply_cycle;

        --------------------------------------------------------------------
        -- Clear every processing element
        --------------------------------------------------------------------

        procedure clear_all is
        begin

            apply_cycle(
                clears => ALL_PES,
                en_val => '0'
            );

        end procedure clear_all;

    begin

        report "========================================"
            severity note;

        report "Starting compute array tests: " &
            config_name
            severity note;

        --------------------------------------------------------------------
        -- TC01: Global reset
        --------------------------------------------------------------------

        start_test("TC01 - Global reset");

        apply_cycle(
            rst_val => '1',
            en_val  => '0'
        );

        --------------------------------------------------------------------
        -- TC02: Parallel multiplication
        --------------------------------------------------------------------

        start_test("TC02 - Parallel multiplication");

        for i in 0 to DSP_COUNT - 1 loop

            vector_a(i) := i + 1;
            vector_b(i) := i + 2;

        end loop;

        apply_cycle(vector_a, vector_b);

        --------------------------------------------------------------------
        -- TC03: Parallel accumulation
        --------------------------------------------------------------------

        start_test("TC03 - Parallel accumulation");

        apply_cycle(vector_a, vector_b);

        --------------------------------------------------------------------
        -- TC04: Signed operands
        --------------------------------------------------------------------

        start_test("TC04 - Signed operands");

        clear_all;

        for i in 0 to DSP_COUNT - 1 loop

            vector_a(i) := -(i + 1);

            if i mod 2 = 0 then

                vector_b(i) := i + 2;

            else

                vector_b(i) := -(i + 2);

            end if;

        end loop;

        apply_cycle(vector_a, vector_b);

        --------------------------------------------------------------------
        -- TC05: Global enable disabled
        --------------------------------------------------------------------

        start_test("TC05 - Global enable disabled");

        vector_a := (others => 7);
        vector_b := (others => 9);

        apply_cycle(
            a_values => vector_a,
            b_values => vector_b,
            en_val   => '0'
        );

        --------------------------------------------------------------------
        -- TC06: Individual PE enable
        --------------------------------------------------------------------

        start_test("TC06 - Individual PE enable");

        for pe in 0 to PARALLELISM - 1 loop

            clear_all;

            active_pes := NO_PES;
            active_pes(pe) := '1';

            apply_cycle(
                a_values => vector_a,
                b_values => vector_b,
                pes      => active_pes
            );

        end loop;

        --------------------------------------------------------------------
        -- TC07: Individual MAC lane enable
        --------------------------------------------------------------------

        start_test("TC07 - Individual MAC lane enable");

        for lane in 0 to DSP_COUNT - 1 loop

            clear_all;

            active_lanes := NO_LANES;
            active_lanes(lane) := '1';

            apply_cycle(
                a_values => vector_a,
                b_values => vector_b,
                lanes    => active_lanes
            );

        end loop;

        --------------------------------------------------------------------
        -- TC08: Individual PE clear
        --------------------------------------------------------------------

        start_test("TC08 - Individual PE clear");

        clear_all;

        apply_cycle(vector_a, vector_b);

        for pe in 0 to PARALLELISM - 1 loop

            clear_pes := NO_PES;
            clear_pes(pe) := '1';

            apply_cycle(
                a_values => vector_a,
                b_values => vector_b,
                clears   => clear_pes,
                lanes    => NO_LANES
            );

        end loop;

        --------------------------------------------------------------------
        -- TC09: Clear while global enable is disabled
        --------------------------------------------------------------------

        start_test("TC09 - Clear with enable disabled");

        apply_cycle(vector_a, vector_b);

        clear_pes := NO_PES;
        clear_pes(0) := '1';

        apply_cycle(
            a_values => vector_a,
            b_values => vector_b,
            clears   => clear_pes,
            en_val   => '0'
        );

        --------------------------------------------------------------------
        -- TC10: Clear priority over accumulation
        --------------------------------------------------------------------

        start_test("TC10 - Global clear priority");

        apply_cycle(vector_a, vector_b);

        apply_cycle(
            a_values => vector_a,
            b_values => vector_b,
            clears   => ALL_PES,
            en_val   => '1'
        );

        --------------------------------------------------------------------
        -- TC11: Reset priority
        --------------------------------------------------------------------

        start_test("TC11 - Reset during accumulation");

        apply_cycle(vector_a, vector_b);

        apply_cycle(
            a_values => vector_a,
            b_values => vector_b,
            rst_val  => '1',
            en_val   => '1'
        );

        --------------------------------------------------------------------
        -- TC12: Partial final accumulation cycle
        --------------------------------------------------------------------

        start_test("TC12 - Partial final cycle");

        clear_all;

        for step in 0 to
            (DOT_LENGTH + MACS_PER_PE - 1) /
            MACS_PER_PE - 1
        loop

            active_lanes := NO_LANES;

            vector_a := (others => MAX_DATA);
            vector_b := (others => MAX_DATA);

            for pe in 0 to PARALLELISM - 1 loop

                for lane in 0 to MACS_PER_PE - 1 loop

                    k_index :=
                        step * MACS_PER_PE + lane;

                    lane_index :=
                        pe * MACS_PER_PE + lane;

                    if k_index < DOT_LENGTH then

                        active_lanes(lane_index) := '1';

                        vector_a(lane_index) :=
                            k_index + 1;

                        vector_b(lane_index) :=
                            pe + 1;

                    end if;

                end loop;

            end loop;

            apply_cycle(
                a_values => vector_a,
                b_values => vector_b,
                lanes    => active_lanes
            );

        end loop;

        --------------------------------------------------------------------
        -- TC13: Arithmetic boundary conditions
        --------------------------------------------------------------------

        start_test("TC13 - Arithmetic boundaries");

        for mode in 0 to 1 loop

            clear_all;

            vector_a := (others => MIN_DATA);

            if mode = 0 then

                vector_b := (others => MIN_DATA);

            else

                vector_b := (others => MAX_DATA);

            end if;

            for step in 0 to
                (DOT_LENGTH + MACS_PER_PE - 1) /
                MACS_PER_PE - 1
            loop

                active_lanes := NO_LANES;

                for pe in 0 to PARALLELISM - 1 loop

                    for lane in 0 to MACS_PER_PE - 1 loop

                        if step * MACS_PER_PE + lane
                            < DOT_LENGTH
                        then

                            active_lanes(
                                pe * MACS_PER_PE + lane
                            ) := '1';

                        end if;

                    end loop;

                end loop;

                apply_cycle(
                    a_values => vector_a,
                    b_values => vector_b,
                    lanes    => active_lanes
                );

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- TC14: Deterministic reference model comparison
        --------------------------------------------------------------------

        start_test("TC14 - Reference model comparison");

        for trial in 0 to NUM_TRIALS - 1 loop

            clear_all;

            for step in 0 to
                (DOT_LENGTH + MACS_PER_PE - 1) /
                MACS_PER_PE - 1
            loop

                active_pes   := NO_PES;
                active_lanes := NO_LANES;

                for pe in 0 to PARALLELISM - 1 loop

                    if (trial + step + pe) mod 3 /= 0 then

                        active_pes(pe) := '1';

                    end if;

                    for lane in 0 to MACS_PER_PE - 1 loop

                        lane_index :=
                            pe * MACS_PER_PE + lane;

                        k_index :=
                            step * MACS_PER_PE + lane;

                        vector_a(lane_index) :=
                            ((trial * 17 +
                              step * 7 +
                              lane_index * 13)
                              mod 256) - 128;

                        vector_b(lane_index) :=
                            ((trial * 11 +
                              step * 19 +
                              lane_index * 5)
                              mod 256) - 128;

                        if k_index < DOT_LENGTH and
                           (trial + lane_index + step)
                           mod 4 /= 0
                        then

                            active_lanes(lane_index) := '1';

                        end if;

                    end loop;

                end loop;

                apply_cycle(
                    a_values => vector_a,
                    b_values => vector_b,
                    pes      => active_pes,
                    lanes    => active_lanes
                );

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- TC15: Complete rectangular matrix multiplication
        --
        -- A: TEST_M x TEST_N
        -- B: TEST_N x TEST_P
        -- C: TEST_M x TEST_P
        --------------------------------------------------------------------

        start_test("TC15 - Matrix multiplication");

        --------------------------------------------------------------------
        -- Initialize matrix A
        --------------------------------------------------------------------

        for i in 0 to TEST_M - 1 loop

            for k in 0 to TEST_N - 1 loop

                matrix_a(i, k) :=
                    ((i * 7 + k * 3) mod 17) - 8;

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- Initialize matrix B
        --------------------------------------------------------------------

        for k in 0 to TEST_N - 1 loop

            for j in 0 to TEST_P - 1 loop

                matrix_b(k, j) :=
                    ((k * 5 + j * 2) mod 19) - 9;

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- Compute independent matrix reference
        --------------------------------------------------------------------

        for i in 0 to TEST_M - 1 loop

            for j in 0 to TEST_P - 1 loop

                matrix_c_ref(i, j) := 0;

                for k in 0 to TEST_N - 1 loop

                    matrix_c_ref(i, j) :=
                        matrix_c_ref(i, j) +
                        matrix_a(i, k) *
                        matrix_b(k, j);

                end loop;

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- Process groups of output matrix elements
        --------------------------------------------------------------------

        for batch in 0 to
            (NUM_RESULTS + PARALLELISM - 1) /
            PARALLELISM - 1
        loop

            clear_all;

            for step in 0 to
                (TEST_N + MACS_PER_PE - 1) /
                MACS_PER_PE - 1
            loop

                vector_a := ZERO_OPERANDS;
                vector_b := ZERO_OPERANDS;

                active_pes   := NO_PES;
                active_lanes := NO_LANES;

                for pe in 0 to PARALLELISM - 1 loop

                    result_index :=
                        batch * PARALLELISM + pe;

                    if result_index < NUM_RESULTS then

                        active_pes(pe) := '1';

                        row_index :=
                            result_index / TEST_P;

                        col_index :=
                            result_index mod TEST_P;

                        for lane in
                            0 to MACS_PER_PE - 1
                        loop

                            k_index :=
                                step * MACS_PER_PE + lane;

                            lane_index :=
                                pe * MACS_PER_PE + lane;

                            if k_index < TEST_N then

                                vector_a(lane_index) :=
                                    matrix_a(
                                        row_index,
                                        k_index
                                    );

                                vector_b(lane_index) :=
                                    matrix_b(
                                        k_index,
                                        col_index
                                    );

                                active_lanes(lane_index) :=
                                    '1';

                            end if;

                        end loop;

                    end if;

                end loop;

                apply_cycle(
                    a_values => vector_a,
                    b_values => vector_b,
                    pes      => active_pes,
                    lanes    => active_lanes
                );

            end loop;

            ----------------------------------------------------------------
            -- Extract computed PE results
            ----------------------------------------------------------------

            for pe in 0 to PARALLELISM - 1 loop

                result_index :=
                    batch * PARALLELISM + pe;

                if result_index < NUM_RESULTS then

                    row_index :=
                        result_index / TEST_P;

                    col_index :=
                        result_index mod TEST_P;

                    matrix_c_dut(row_index, col_index) :=
                        to_integer(
                            signed(
                                result_bus(
                                    (pe + 1) * ACC_WIDTH - 1
                                    downto pe * ACC_WIDTH
                                )
                            )
                        );

                end if;

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- Compare complete result matrices
        --------------------------------------------------------------------

        for i in 0 to TEST_M - 1 loop

            for j in 0 to TEST_P - 1 loop

                check_count := check_count + 1;

                if matrix_c_dut(i, j) /=
                    matrix_c_ref(i, j)
                then

                    fail_count := fail_count + 1;

                    assert false
                        report "[FAIL] " & config_name &
                            " | Matrix C(" &
                            integer'image(i) & "," &
                            integer'image(j) & ")" &
                            " | Expected: " &
                            integer'image(matrix_c_ref(i, j)) &
                            " | Received: " &
                            integer'image(matrix_c_dut(i, j))
                        severity error;

                end if;

            end loop;

        end loop;

        --------------------------------------------------------------------
        -- Disable DUT before completing the test
        --------------------------------------------------------------------

        apply_cycle(
            en_val => '0',
            pes    => NO_PES,
            lanes  => NO_LANES
        );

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

        report "========================================"
            severity note;

        assert fail_count = 0
            report "COMPUTE ARRAY CONFIGURATION FAILED: " &
                config_name
            severity failure;

        report "[PASS] Configuration: " & config_name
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

entity tb_tpu_compute_array is
end entity tb_tpu_compute_array;


architecture sim of tb_tpu_compute_array is

    ------------------------------------------------------------------------
    -- Testbench configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;
    constant TIMEOUT    : time := 50 us;

    constant NUM_CONFIGS : positive := 4;

    type positive_array_t is array (
        natural range <>
    ) of positive;

    constant DSP_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 4, 8, 10);

    constant PE_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 2, 4, 2);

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
    -- Generate test configurations
    ------------------------------------------------------------------------

    gen_tests : for i in 0 to NUM_CONFIGS - 1 generate

        test_inst : entity work.tpu_compute_array_test
            generic map (
                DATA_WIDTH  => 8,
                DSP_COUNT   => DSP_CONFIGS(i),
                PARALLELISM => PE_CONFIGS(i),
                DOT_LENGTH  => 13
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
            report "COMPUTE ARRAY TESTBENCH TIMEOUT"
            severity failure;

        report "========================================"
            severity note;

        report "All compute array configurations passed"
            severity note;

        report "Configurations tested: " &
            integer'image(NUM_CONFIGS)
            severity note;

        report "========================================"
            severity note;

        report "ALL TPU COMPUTE ARRAY TESTS PASSED"
            severity note;

        sim_done <= true;

        wait;

    end process supervisor_proc;

end architecture sim;