
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_mac.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Self-checking unit testbench for the parameterizable signed
--   multiply-accumulate unit. Verifies arithmetic operations,
--   control signals and boundary conditions.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tb_tpu_mac is
end entity tb_tpu_mac;


architecture sim of tb_tpu_mac is

    ------------------------------------------------------------------------
    -- Testbench configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;

    constant DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;

    constant ACC_WIDTH : positive :=
        accumulator_width(DATA_WIDTH, DEFAULT_N);

    constant MAX_DATA : integer := 2**(DATA_WIDTH - 1) - 1;
    constant MIN_DATA : integer := -2**(DATA_WIDTH - 1);

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '0';
    signal en    : std_logic := '0';
    signal clear : std_logic := '0';

    signal a : signed(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    signal b : signed(DATA_WIDTH - 1 downto 0) :=
        (others => '0');

    signal acc : signed(ACC_WIDTH - 1 downto 0);

    signal sim_done : boolean := false;

begin

    ------------------------------------------------------------------------
    -- Device under test
    ------------------------------------------------------------------------

    dut : entity work.tpu_mac
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            ACC_WIDTH  => ACC_WIDTH
        )
        port map (
            clk_i   => clk,
            rst_i   => rst,
            en_i    => en,
            clear_i => clear,
            a_i     => a,
            b_i     => b,
            acc_o   => acc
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

        variable test_count : natural := 0;
        variable fail_count : natural := 0;

        --------------------------------------------------------------------
        -- Apply inputs for one clock cycle
        --------------------------------------------------------------------

        procedure apply_cycle (
            constant a_val     : in integer   := 0;
            constant b_val     : in integer   := 0;
            constant en_val    : in std_logic := '1';
            constant clear_val : in std_logic := '0';
            constant rst_val   : in std_logic := '0'
        ) is
        begin
            wait until falling_edge(clk);

            a     <= to_signed(a_val, DATA_WIDTH);
            b     <= to_signed(b_val, DATA_WIDTH);
            en    <= en_val;
            clear <= clear_val;
            rst   <= rst_val;

            wait until rising_edge(clk);
            wait for 1 ns;
        end procedure apply_cycle;

        --------------------------------------------------------------------
        -- Check accumulator result
        --------------------------------------------------------------------

        procedure check_result (
            constant expected  : in integer;
            constant test_name : in string
        ) is
        begin
            test_count := test_count + 1;

            if acc = to_signed(expected, ACC_WIDTH) then

                report "[PASS] " & test_name &
                    " | Result: " & integer'image(expected)
                    severity note;

            else

                fail_count := fail_count + 1;

                assert false
                    report "[FAIL] " & test_name &
                        " | Expected: " & integer'image(expected) &
                        " | Received: " & integer'image(to_integer(acc))
                    severity error;

            end if;
        end procedure check_result;

    begin

        report "========================================"
            severity note;
        report "Starting tpu_mac unit tests"
            severity note;
        report "========================================"
            severity note;

        --------------------------------------------------------------------
        -- TC01: Synchronous reset
        --------------------------------------------------------------------

        apply_cycle(
            rst_val => '1',
            en_val  => '0'
        );

        check_result(0, "TC01 - Synchronous reset");

        --------------------------------------------------------------------
        -- TC02: Positive multiplication
        --------------------------------------------------------------------

        apply_cycle(3, 4);

        check_result(12, "TC02 - Positive multiplication");

        --------------------------------------------------------------------
        -- TC03: Accumulation
        --------------------------------------------------------------------

        apply_cycle(2, 5);

        check_result(22, "TC03 - Accumulation");

        --------------------------------------------------------------------
        -- TC04: Negative operand
        --------------------------------------------------------------------

        apply_cycle(-3, 4);

        check_result(10, "TC04 - Negative operand");

        --------------------------------------------------------------------
        -- TC05: Two negative operands
        --------------------------------------------------------------------

        apply_cycle(-2, -3);

        check_result(16, "TC05 - Two negative operands");

        --------------------------------------------------------------------
        -- TC06: Clock enable disabled
        --------------------------------------------------------------------

        apply_cycle(
            a_val  => 7,
            b_val  => 8,
            en_val => '0'
        );

        check_result(16, "TC06 - Enable disabled");

        --------------------------------------------------------------------
        -- TC07: Clear priority over enable
        --------------------------------------------------------------------

        apply_cycle(
            a_val     => 7,
            b_val     => 8,
            en_val    => '1',
            clear_val => '1'
        );

        check_result(0, "TC07 - Clear priority");

        --------------------------------------------------------------------
        -- TC08: Multiplication by zero
        --------------------------------------------------------------------

        apply_cycle(0, 7);

        check_result(0, "TC08 - Multiplication by zero");

        --------------------------------------------------------------------
        -- TC09: Maximum positive operands
        --------------------------------------------------------------------

        apply_cycle(MAX_DATA, MAX_DATA);

        check_result(
            MAX_DATA * MAX_DATA,
            "TC09 - Maximum positive operands"
        );

        --------------------------------------------------------------------
        -- TC10: Minimum and maximum operands
        --------------------------------------------------------------------

        apply_cycle(clear_val => '1');

        apply_cycle(MIN_DATA, MAX_DATA);

        check_result(
            MIN_DATA * MAX_DATA,
            "TC10 - Negative boundary product"
        );

        --------------------------------------------------------------------
        -- TC11: Two minimum operands
        --------------------------------------------------------------------

        apply_cycle(clear_val => '1');

        apply_cycle(MIN_DATA, MIN_DATA);

        check_result(
            MIN_DATA * MIN_DATA,
            "TC11 - Maximum signed product"
        );

        --------------------------------------------------------------------
        -- TC12: Complete dot product
        --
        -- A = [ 2, -3,  4,  5 ]
        -- B = [ 3,  2, -1,  4 ]
        --
        -- Expected result = 16
        --------------------------------------------------------------------

        apply_cycle(clear_val => '1');

        apply_cycle(2, 3);
        apply_cycle(-3, 2);
        apply_cycle(4, -1);
        apply_cycle(5, 4);

        check_result(16, "TC12 - Complete dot product");

        --------------------------------------------------------------------
        -- TC13: Reset priority over clear and enable
        --------------------------------------------------------------------

        apply_cycle(
            a_val     => 7,
            b_val     => 8,
            en_val    => '1',
            clear_val => '1',
            rst_val   => '1'
        );

        check_result(0, "TC13 - Reset priority");

        --------------------------------------------------------------------
        -- TC14: Extended accumulator width
        --------------------------------------------------------------------

        apply_cycle(clear_val => '1');

        for i in 1 to DEFAULT_N loop
            apply_cycle(MIN_DATA, MIN_DATA);
        end loop;

        check_result(
            DEFAULT_N * MIN_DATA * MIN_DATA,
            "TC14 - Extended accumulator width"
        );

        --------------------------------------------------------------------
        -- Final test summary
        --------------------------------------------------------------------

        report "========================================"
            severity note;

        report "Simulation completed"
            severity note;

        report "Total tests : " &
            integer'image(test_count)
            severity note;

        report "Passed      : " &
            integer'image(test_count - fail_count)
            severity note;

        report "Failed      : " &
            integer'image(fail_count)
            severity note;

        report "========================================"
            severity note;

        sim_done <= true;

        assert fail_count = 0
            report "TPU MAC TESTBENCH FAILED"
            severity failure;

        report "ALL TPU MAC TESTS PASSED"
            severity note;

        wait;

    end process stim_proc;

end architecture sim;
