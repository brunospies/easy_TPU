
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_matrix_memory.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Self-checking unit testbench for the parameterizable matrix memory.
--   Verifies synchronous read and write operations, address boundaries,
--   enable signals, data retention and read-first behavior across
--   all supported memory style configurations.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tb_tpu_matrix_memory is
end entity tb_tpu_matrix_memory;


architecture sim of tb_tpu_matrix_memory is

    ------------------------------------------------------------------------
    -- Testbench configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;

    constant DATA_WIDTH : positive := 8;
    constant DEPTH      : positive := 15;

    constant MEM_ADDR_WIDTH : positive := addr_width(DEPTH);

    constant NUM_STYLES : positive := 4;

    ------------------------------------------------------------------------
    -- Memory style definitions
    ------------------------------------------------------------------------

    function get_mem_style(index : natural) return string is
    begin
        case index is
            when 0      => return "auto";
            when 1      => return "block";
            when 2      => return "distributed";
            when 3      => return "registers";
            when others => return "invalid";
        end case;
    end function;

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    subtype data_t is
        std_logic_vector(DATA_WIDTH - 1 downto 0);

    subtype address_t is
        unsigned(MEM_ADDR_WIDTH - 1 downto 0);

    type read_data_array_t is
        array (0 to NUM_STYLES - 1) of data_t;

    type reference_memory_t is
        array (0 to DEPTH - 1) of data_t;

    ------------------------------------------------------------------------
    -- Internal signals
    ------------------------------------------------------------------------

    signal clk : std_logic := '0';

    signal wr_en   : std_logic := '0';
    signal wr_addr : address_t := (others => '0');
    signal wr_data : data_t    := (others => '0');

    signal rd_en   : std_logic := '0';
    signal rd_addr : address_t := (others => '0');
    signal rd_data : read_data_array_t;

    signal sim_done : boolean := false;

begin

    ------------------------------------------------------------------------
    -- Devices under test
    ------------------------------------------------------------------------

    gen_memories : for i in 0 to NUM_STYLES - 1 generate

        dut : entity work.tpu_matrix_memory
            generic map (
                DATA_WIDTH => DATA_WIDTH,
                DEPTH      => DEPTH,
                MEM_STYLE  => get_mem_style(i)
            )
            port map (
                clk_i     => clk,

                wr_en_i   => wr_en,
                wr_addr_i => wr_addr,
                wr_data_i => wr_data,

                rd_en_i   => rd_en,
                rd_addr_i => rd_addr,
                rd_data_o => rd_data(i)
            );

    end generate gen_memories;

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
        -- Test counters and reference memory
        --------------------------------------------------------------------

        variable test_count  : natural := 0;
        variable check_count : natural := 0;
        variable fail_count  : natural := 0;

        variable reference_memory : reference_memory_t;

        --------------------------------------------------------------------
        -- Apply inputs for one clock cycle
        --------------------------------------------------------------------

        procedure apply_cycle (
            constant write_en   : in std_logic := '0';
            constant write_addr : in natural   := 0;
            constant write_data : in integer   := 0;

            constant read_en    : in std_logic := '0';
            constant read_addr  : in natural   := 0
        ) is
        begin

            wait until falling_edge(clk);

            wr_en   <= write_en;
            wr_addr <= to_unsigned(write_addr, MEM_ADDR_WIDTH);

            wr_data <= std_logic_vector(
                to_signed(write_data, DATA_WIDTH)
            );

            rd_en   <= read_en;
            rd_addr <= to_unsigned(read_addr, MEM_ADDR_WIDTH);

            wait until rising_edge(clk);
            wait for 1 ns;

        end procedure apply_cycle;

        --------------------------------------------------------------------
        -- Write one memory element
        --------------------------------------------------------------------

        procedure write_word (
            constant address : in natural;
            constant value   : in integer
        ) is
        begin

            apply_cycle(
                write_en   => '1',
                write_addr => address,
                write_data => value
            );

        end procedure write_word;

        --------------------------------------------------------------------
        -- Read one memory element
        --------------------------------------------------------------------

        procedure read_word (
            constant address : in natural
        ) is
        begin

            apply_cycle(
                read_en   => '1',
                read_addr => address
            );

        end procedure read_word;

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
        -- Check all memory configurations
        --------------------------------------------------------------------

        procedure check_result (
            constant expected  : in integer;
            constant test_name : in string
        ) is

            variable expected_data : data_t;

        begin

            expected_data := std_logic_vector(
                to_signed(expected, DATA_WIDTH)
            );

            for i in 0 to NUM_STYLES - 1 loop

                check_count := check_count + 1;

                if rd_data(i) = expected_data then

                    report "[PASS] " & test_name &
                        " | Style: " & get_mem_style(i) &
                        " | Result: " & integer'image(expected)
                        severity note;

                else

                    fail_count := fail_count + 1;

                    assert false
                        report "[FAIL] " & test_name &
                            " | Style: " & get_mem_style(i) &
                            " | Expected: " &
                            integer'image(expected) &
                            " | Received: 0x" &
                            to_hstring(rd_data(i))
                        severity error;

                end if;

            end loop;

        end procedure check_result;

    begin

        report "========================================"
            severity note;

        report "Starting tpu_matrix_memory unit tests"
            severity note;

        report "========================================"
            severity note;

        --------------------------------------------------------------------
        -- TC01: Basic write and read
        --------------------------------------------------------------------

        start_test("TC01 - Basic write and read");

        write_word(3, 42);
        read_word(3);

        check_result(42, "Basic write and read");

        --------------------------------------------------------------------
        -- TC02: First memory address
        --------------------------------------------------------------------

        start_test("TC02 - First memory address");

        write_word(0, 17);
        read_word(0);

        check_result(17, "First memory address");

        --------------------------------------------------------------------
        -- TC03: Last memory address
        --------------------------------------------------------------------

        start_test("TC03 - Last memory address");

        write_word(DEPTH - 1, 127);
        read_word(DEPTH - 1);

        check_result(127, "Last memory address");

        --------------------------------------------------------------------
        -- TC04: Data overwrite
        --------------------------------------------------------------------

        start_test("TC04 - Data overwrite");

        write_word(3, 25);
        read_word(3);

        check_result(25, "Data overwrite");

        --------------------------------------------------------------------
        -- TC05: Write enable disabled
        --------------------------------------------------------------------

        start_test("TC05 - Write enable disabled");

        apply_cycle(
            write_en   => '0',
            write_addr => 3,
            write_data => 99
        );

        read_word(3);

        check_result(25, "Write enable disabled");

        --------------------------------------------------------------------
        -- TC06: Read enable disabled
        --------------------------------------------------------------------

        start_test("TC06 - Read enable disabled");

        read_word(3);

        apply_cycle(
            read_en   => '0',
            read_addr => DEPTH - 1
        );

        check_result(25, "Read output retained");

        --------------------------------------------------------------------
        -- TC07: Synchronous read
        --------------------------------------------------------------------

        start_test("TC07 - Synchronous read");

        wait until falling_edge(clk);

        wr_en   <= '0';
        rd_en   <= '1';
        rd_addr <= to_unsigned(DEPTH - 1, MEM_ADDR_WIDTH);

        wait for 1 ns;

        check_result(25, "Before rising edge");

        wait until rising_edge(clk);
        wait for 1 ns;

        check_result(127, "After rising edge");

        --------------------------------------------------------------------
        -- TC08: Simultaneous read and write
        --       Different addresses
        --------------------------------------------------------------------

        start_test("TC08 - Independent read and write");

        write_word(5, 33);

        apply_cycle(
            write_en   => '1',
            write_addr => 6,
            write_data => 88,

            read_en    => '1',
            read_addr  => 5
        );

        check_result(33, "Simultaneous read");

        read_word(6);

        check_result(88, "Simultaneous write");

        --------------------------------------------------------------------
        -- TC09: Simultaneous read and write
        --       Same address - READ_FIRST
        --------------------------------------------------------------------

        start_test("TC09 - Read-first behavior");

        write_word(7, 10);

        apply_cycle(
            write_en   => '1',
            write_addr => 7,
            write_data => 55,

            read_en    => '1',
            read_addr  => 7
        );

        check_result(10, "Read-first old data");

        --------------------------------------------------------------------
        -- TC10: New data after simultaneous access
        --------------------------------------------------------------------

        start_test("TC10 - Read-first new data");

        read_word(7);

        check_result(55, "Read-first new data");

        --------------------------------------------------------------------
        -- TC11: Full memory write and read
        --------------------------------------------------------------------

        start_test("TC11 - Full memory verification");

        for i in 0 to DEPTH - 1 loop

            reference_memory(i) := std_logic_vector(
                to_signed((i * 13 mod 256) - 128, DATA_WIDTH)
            );

            write_word(
                i,
                to_integer(signed(reference_memory(i)))
            );

        end loop;

        for i in 0 to DEPTH - 1 loop

            read_word(i);

            check_result(
                to_integer(signed(reference_memory(i))),
                "Memory address " & integer'image(i)
            );

        end loop;

        --------------------------------------------------------------------
        -- TC12: Signed data representation
        --------------------------------------------------------------------

        start_test("TC12 - Signed data representation");

        write_word(2, -42);
        read_word(2);

        check_result(-42, "Negative value");

        write_word(2, -128);
        read_word(2);

        check_result(-128, "Minimum signed value");

        write_word(2, 127);
        read_word(2);

        check_result(127, "Maximum signed value");

        --------------------------------------------------------------------
        -- TC13: Data retention during idle cycles
        --------------------------------------------------------------------

        start_test("TC13 - Data retention");

        write_word(8, 63);
        read_word(8);

        for i in 1 to 5 loop

            apply_cycle;

        end loop;

        check_result(63, "Read output retention");

        read_word(8);

        check_result(63, "Stored data retention");

        --------------------------------------------------------------------
        -- TC14: Memory style functional equivalence
        --------------------------------------------------------------------

        start_test("TC14 - Memory style equivalence");

        for i in 0 to DEPTH - 1 loop

            write_word(i, i - DEPTH);

        end loop;

        for i in 0 to DEPTH - 1 loop

            read_word(i);

            check_result(
                i - DEPTH,
                "Style equivalence at address " &
                integer'image(i)
            );

        end loop;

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
            report "TPU MEMORY TESTBENCH FAILED"
            severity failure;

        report "ALL TPU MEMORY TESTS PASSED"
            severity note;

        wait;

    end process stim_proc;

end architecture sim;
