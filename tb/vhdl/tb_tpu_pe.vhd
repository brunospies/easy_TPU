
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_pe.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Self-checking unit testbench for the parameterizable processing
--   element. Verifies parallel MAC operations, individual lane
--   enables, accumulation, reduction, boundary conditions and
--   single-lane operation.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tb_tpu_pe is
end entity tb_tpu_pe;


architecture sim of tb_tpu_pe is

    ------------------------------------------------------------------------
    -- Testbench configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;

    constant DATA_WIDTH : positive := 8;
    constant NUM_MACS   : positive := 4;
    constant DOT_LENGTH : positive := 10;

    constant ACC_WIDTH : positive :=
        accumulator_width(DATA_WIDTH, DOT_LENGTH);

    constant MAX_DATA : integer := 2**(DATA_WIDTH - 1) - 1;
    constant MIN_DATA : integer := -2**(DATA_WIDTH - 1);

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    type operand_array_t is array (
        natural range <>
    ) of integer;

    subtype lane_mask_t is
        std_logic_vector(NUM_MACS - 1 downto 0);

    subtype packed_data_t is
        std_logic_vector(NUM_MACS * DATA_WIDTH - 1 downto 0);

    constant ALL_LANES : lane_mask_t := (others => '1');
    constant NO_LANES  : lane_mask_t := (others => '0');

    constant ZERO_OPERANDS : operand_array_t(0 to NUM_MACS - 1) :=
        (others => 0);

    ------------------------------------------------------------------------
    -- Main DUT signals
    ------------------------------------------------------------------------

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '0';
    signal en    : std_logic := '0';
    signal clear : std_logic := '0';

    signal lane_en : lane_mask_t := (others => '0');

    signal a : packed_data_t := (others => '0');
    signal b : packed_data_t := (others => '0');

    signal result : signed(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Single-lane DUT signals
    ------------------------------------------------------------------------

    signal single_rst   : std_logic := '0';
    signal single_en    : std_logic := '0';
    signal single_clear : std_logic := '0';

    signal single_lane_en :
        std_logic_vector(0 downto 0) := "0";

    signal single_a :
        std_logic_vector(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    signal single_b :
        std_logic_vector(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    signal single_result :
        signed(ACC_WIDTH - 1 downto 0);

    ------------------------------------------------------------------------
    -- Simulation control
    ------------------------------------------------------------------------

    signal sim_done : boolean := false;

    ------------------------------------------------------------------------
    -- Pack integer operands into the PE input bus
    ------------------------------------------------------------------------

    function pack_operands(
        operands : operand_array_t
    ) return packed_data_t is

        variable packed_value : packed_data_t :=
            (others => '0');

    begin

        assert operands'length = NUM_MACS
            report "Invalid operand array length"
            severity failure;

        for i in 0 to NUM_MACS - 1 loop

            packed_value(
                (i + 1) * DATA_WIDTH - 1
                downto i * DATA_WIDTH
            ) := std_logic_vector(
                to_signed(
                    operands(operands'low + i),
                    DATA_WIDTH
                )
            );

        end loop;

        return packed_value;

    end function pack_operands;

begin

    ------------------------------------------------------------------------
    -- Main device under test
    ------------------------------------------------------------------------

    dut : entity work.tpu_pe
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            ACC_WIDTH  => ACC_WIDTH,
            NUM_MACS   => NUM_MACS
        )
        port map (
            clk_i     => clk,
            rst_i     => rst,
            en_i      => en,
            clear_i   => clear,
            lane_en_i => lane_en,
            a_i       => a,
            b_i       => b,
            result_o  => result
        );

    ------------------------------------------------------------------------
    -- Single-lane device under test
    ------------------------------------------------------------------------

    dut_single : entity work.tpu_pe
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            ACC_WIDTH  => ACC_WIDTH,
            NUM_MACS   => 1
        )
        port map (
            clk_i     => clk,
            rst_i     => single_rst,
            en_i      => single_en,
            clear_i   => single_clear,
            lane_en_i => single_lane_en,
            a_i       => single_a,
            b_i       => single_b,
            result_o  => single_result
        );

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
        -- Reference model variables
        --------------------------------------------------------------------

        variable expected_result : integer := 0;

        variable vector_a :
            operand_array_t(0 to NUM_MACS - 1);

        variable vector_b :
            operand_array_t(0 to NUM_MACS - 1);

        variable active_lanes : lane_mask_t;

        --------------------------------------------------------------------
        -- Apply inputs to the main PE
        --------------------------------------------------------------------

        procedure apply_cycle (
            constant a_values  : in operand_array_t :=
                ZERO_OPERANDS;

            constant b_values  : in operand_array_t :=
                ZERO_OPERANDS;

            constant lanes     : in lane_mask_t := ALL_LANES;
            constant en_val    : in std_logic := '1';
            constant clear_val : in std_logic := '0';
            constant rst_val   : in std_logic := '0'
        ) is
        begin

            wait until falling_edge(clk);

            a       <= pack_operands(a_values);
            b       <= pack_operands(b_values);
            lane_en <= lanes;

            en    <= en_val;
            clear <= clear_val;
            rst   <= rst_val;

            wait until rising_edge(clk);
            wait for 1 ns;

        end procedure apply_cycle;

        --------------------------------------------------------------------
        -- Apply inputs to the single-lane PE
        --------------------------------------------------------------------

        procedure apply_single_cycle (
            constant a_val     : in integer := 0;
            constant b_val     : in integer := 0;
            constant lane_val  : in std_logic := '1';
            constant en_val    : in std_logic := '1';
            constant clear_val : in std_logic := '0';
            constant rst_val   : in std_logic := '0'
        ) is
        begin

            wait until falling_edge(clk);

            single_a <= std_logic_vector(
                to_signed(a_val, DATA_WIDTH)
            );

            single_b <= std_logic_vector(
                to_signed(b_val, DATA_WIDTH)
            );

            single_lane_en(0) <= lane_val;

            single_en    <= en_val;
            single_clear <= clear_val;
            single_rst   <= rst_val;

            wait until rising_edge(clk);
            wait for 1 ns;

        end procedure apply_single_cycle;

        --------------------------------------------------------------------
        -- Start a new test case
        --------------------------------------------------------------------

        procedure start_test (
            constant test_name : in string
        ) is
        begin

            test_count := test_count + 1;

            report "[TEST] " & test_name
                severity note;

        end procedure start_test;

        --------------------------------------------------------------------
        -- Check simulation result
        --------------------------------------------------------------------

        procedure check_result (
            constant expected  : in integer;
            constant test_name : in string;
            constant actual    : in signed
        ) is
        begin

            check_count := check_count + 1;

            if actual = to_signed(expected, actual'length) then

                report "[PASS] " & test_name &
                    " | Result: " & integer'image(expected)
                    severity note;

            else

                fail_count := fail_count + 1;

                assert false
                    report "[FAIL] " & test_name &
                        " | Expected: " &
                        integer'image(expected) &
                        " | Received: 0x" &
                        to_hstring(std_logic_vector(actual))
                    severity error;

            end if;

        end procedure check_result;

    begin

        report "========================================"
            severity note;

        report "Starting tpu_pe unit tests"
            severity note;

        report "========================================"
            severity note;

        --------------------------------------------------------------------
        -- TC01: Synchronous reset
        --------------------------------------------------------------------

        start_test("TC01 - Synchronous reset");

        apply_cycle(
            rst_val => '1',
            en_val  => '0'
        );

        check_result(0, "Synchronous reset", result);

        --------------------------------------------------------------------
        -- TC02: Parallel multiplication
        --
        -- 1*5 + 2*6 + 3*7 + 4*8 = 70
        --------------------------------------------------------------------

        start_test("TC02 - Parallel multiplication");

        apply_cycle(
            a_values => (1, 2, 3, 4),
            b_values => (5, 6, 7, 8)
        );

        check_result(70, "Parallel multiplication", result);

        --------------------------------------------------------------------
        -- TC03: Parallel accumulation
        --
        -- 70 + 2*2 + 3*3 + 4*4 + 1*11 = 110
        --------------------------------------------------------------------

        start_test("TC03 - Parallel accumulation");

        apply_cycle(
            a_values => (2, 3, 4, 1),
            b_values => (2, 3, 4, 11)
        );

        check_result(110, "Parallel accumulation", result);

        --------------------------------------------------------------------
        -- TC04: Signed operands
        --
        -- (-2)*3 + 4*(-5) + (-3)*(-4) + 0*7 = -14
        --------------------------------------------------------------------

        start_test("TC04 - Signed operands");

        apply_cycle(clear_val => '1');

        apply_cycle(
            a_values => (-2, 4, -3, 0),
            b_values => (3, -5, -4, 7)
        );

        check_result(-14, "Signed operands", result);

        --------------------------------------------------------------------
        -- TC05: Global enable disabled
        --------------------------------------------------------------------

        start_test("TC05 - Global enable disabled");

        apply_cycle(
            a_values => (10, 10, 10, 10),
            b_values => (10, 10, 10, 10),
            en_val   => '0'
        );

        check_result(-14, "Global enable disabled", result);

        --------------------------------------------------------------------
        -- TC06: All lanes disabled
        --------------------------------------------------------------------

        start_test("TC06 - All lanes disabled");

        apply_cycle(
            a_values => (10, 10, 10, 10),
            b_values => (10, 10, 10, 10),
            lanes    => NO_LANES
        );

        check_result(-14, "All lanes disabled", result);

        --------------------------------------------------------------------
        -- TC07: Individual lane enabling
        --------------------------------------------------------------------

        start_test("TC07 - Individual lane enabling");

        for i in 0 to NUM_MACS - 1 loop

            apply_cycle(clear_val => '1');

            active_lanes := (others => '0');
            active_lanes(i) := '1';

            apply_cycle(
                a_values => (2, 3, 4, 5),
                b_values => (3, 4, 5, 6),
                lanes    => active_lanes
            );

            check_result(
                (i + 2) * (i + 3),
                "Individual lane " & integer'image(i),
                result
            );

        end loop;

        --------------------------------------------------------------------
        -- TC08: Partial lane mask
        --
        -- Active lanes: 0 and 2
        -- 2*3 + 4*6 = 30
        --------------------------------------------------------------------

        start_test("TC08 - Partial lane mask");

        apply_cycle(clear_val => '1');

        apply_cycle(
            a_values => (2, 10, 4, 10),
            b_values => (3, 10, 6, 10),
            lanes    => "0101"
        );

        check_result(30, "Partial lane mask", result);

        --------------------------------------------------------------------
        -- TC09: Clear priority
        --------------------------------------------------------------------

        start_test("TC09 - Clear priority");

        apply_cycle(
            a_values  => (10, 10, 10, 10),
            b_values  => (10, 10, 10, 10),
            en_val    => '1',
            clear_val => '1'
        );

        check_result(0, "Clear priority", result);

        --------------------------------------------------------------------
        -- TC10: Complete eight-element dot product
        --
        -- A = [ 2, -3,  4, 5, 1,  2, -1, 3 ]
        -- B = [ 3,  2, -1, 4, 2, -3,  4, 2 ]
        --------------------------------------------------------------------

        start_test("TC10 - Eight-element dot product");

        apply_cycle(clear_val => '1');

        apply_cycle(
            a_values => (2, -3, 4, 5),
            b_values => (3, 2, -1, 4)
        );

        check_result(16, "First accumulation cycle", result);

        apply_cycle(
            a_values => (1, 2, -1, 3),
            b_values => (2, -3, 4, 2)
        );

        check_result(14, "Complete dot product", result);

        --------------------------------------------------------------------
        -- TC11: Non-multiple dot product length
        --
        -- A = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
        -- B = [1, 1, 1, 1, 1, 1, 1, 1, 2,  3]
        --
        -- Expected result = 36 + 18 + 30 = 84
        --------------------------------------------------------------------

        start_test("TC11 - Non-multiple dot product length");

        apply_cycle(clear_val => '1');

        apply_cycle(
            a_values => (1, 2, 3, 4),
            b_values => (1, 1, 1, 1)
        );

        check_result(10, "First accumulation cycle", result);

        apply_cycle(
            a_values => (5, 6, 7, 8),
            b_values => (1, 1, 1, 1)
        );

        check_result(36, "Second accumulation cycle", result);

        apply_cycle(
            a_values => (9, 10, 127, 127),
            b_values => (2, 3, 127, 127),
            lanes    => "0011"
        );

        check_result(84, "Partial final cycle", result);

        --------------------------------------------------------------------
        -- TC12: Maximum signed accumulation
        --------------------------------------------------------------------

        start_test("TC12 - Maximum signed accumulation");

        apply_cycle(clear_val => '1');

        for cycle in 0 to
            (DOT_LENGTH + NUM_MACS - 1) / NUM_MACS - 1
        loop

            active_lanes := (others => '0');

            for i in 0 to NUM_MACS - 1 loop

                if cycle * NUM_MACS + i < DOT_LENGTH then

                    active_lanes(i) := '1';

                end if;

            end loop;

            apply_cycle(
                a_values => (0 to NUM_MACS - 1 => MIN_DATA),
                b_values => (0 to NUM_MACS - 1 => MIN_DATA),
                lanes    => active_lanes
            );

        end loop;

        check_result(
            DOT_LENGTH * MIN_DATA * MIN_DATA,
            "Maximum signed accumulation",
            result
        );

        --------------------------------------------------------------------
        -- TC13: Minimum signed accumulation
        --------------------------------------------------------------------

        start_test("TC13 - Minimum signed accumulation");

        apply_cycle(clear_val => '1');

        for cycle in 0 to
            (DOT_LENGTH + NUM_MACS - 1) / NUM_MACS - 1
        loop

            active_lanes := (others => '0');

            for i in 0 to NUM_MACS - 1 loop

                if cycle * NUM_MACS + i < DOT_LENGTH then

                    active_lanes(i) := '1';

                end if;

            end loop;

            apply_cycle(
                a_values => (0 to NUM_MACS - 1 => MIN_DATA),
                b_values => (0 to NUM_MACS - 1 => MAX_DATA),
                lanes    => active_lanes
            );

        end loop;

        check_result(
            DOT_LENGTH * MIN_DATA * MAX_DATA,
            "Minimum signed accumulation",
            result
        );

        --------------------------------------------------------------------
        -- TC14: Reset during accumulation
        --------------------------------------------------------------------

        start_test("TC14 - Reset during accumulation");

        apply_cycle(
            a_values  => (10, 10, 10, 10),
            b_values  => (10, 10, 10, 10),
            rst_val   => '1',
            clear_val => '0',
            en_val    => '1'
        );

        check_result(0, "Reset priority", result);

        --------------------------------------------------------------------
        -- TC15: Deterministic reference model
        --------------------------------------------------------------------

        start_test("TC15 - Reference model comparison");

        for trial in 0 to 19 loop

            apply_cycle(clear_val => '1');

            expected_result := 0;

            for cycle in 0 to 2 loop

                active_lanes := (others => '0');

                for i in 0 to NUM_MACS - 1 loop

                    vector_a(i) :=
                        ((trial * 17 + cycle * 7 + i * 13)
                        mod 256) - 128;

                    vector_b(i) :=
                        ((trial * 11 + cycle * 19 + i * 5)
                        mod 256) - 128;

                    if cycle * NUM_MACS + i < DOT_LENGTH then

                        active_lanes(i) := '1';

                        expected_result := expected_result +
                            vector_a(i) * vector_b(i);

                    end if;

                end loop;

                apply_cycle(
                    a_values => vector_a,
                    b_values => vector_b,
                    lanes    => active_lanes
                );

                check_result(
                    expected_result,
                    "Reference trial " & integer'image(trial) &
                    " cycle " & integer'image(cycle),
                    result
                );

            end loop;

        end loop;

        -- Disable the main PE before single-lane tests.

        apply_cycle(en_val => '0');

        --------------------------------------------------------------------
        -- TC16: Single-lane PE
        --------------------------------------------------------------------

        start_test("TC16 - Single-lane PE");

        apply_single_cycle(
            rst_val => '1',
            en_val  => '0'
        );

        check_result(0, "Single-lane reset", single_result);

        apply_single_cycle(2, 3);
        apply_single_cycle(-3, 2);
        apply_single_cycle(4, -1);
        apply_single_cycle(5, 4);

        check_result(16, "Single-lane dot product", single_result);

        apply_single_cycle(
            a_val    => 10,
            b_val    => 10,
            lane_val => '0'
        );

        check_result(16, "Single-lane disabled", single_result);

        apply_single_cycle(clear_val => '1');

        check_result(0, "Single-lane clear", single_result);

        --------------------------------------------------------------------
        -- Final test summary
        --------------------------------------------------------------------

        report "========================================"
            severity note;

        report "Simulation completed"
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

        sim_done <= true;

        assert fail_count = 0
            report "TPU PE TESTBENCH FAILED"
            severity failure;

        report "ALL TPU PE TESTS PASSED"
            severity note;

        wait;

    end process stim_proc;

end architecture sim;
