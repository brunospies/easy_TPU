
--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_memory_bank.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
--
-- Description :
--   Parameterizable self-checking testbench for the interleaved
--   memory banking module. Verifies logical write address decoding,
--   parallel bank reads, independent read enables, synchronous
--   behavior, read-first collisions and memory boundary conditions
--   using an independent linear reference memory.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.tpu_pkg.all;

entity tpu_memory_bank_test is
    generic (
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;
        DEPTH      : positive := DEFAULT_M * DEFAULT_N;
        NUM_BANKS  : positive := DEFAULT_DSP_COUNT;
        MEM_STYLE  : string   := DEFAULT_MEM_STYLE
    );
    port (
        clk_i  : in  std_logic;
        done_o : out std_logic := '0'
    );
end entity tpu_memory_bank_test;


architecture sim of tpu_memory_bank_test is

    ------------------------------------------------------------------------
    -- Test configuration
    ------------------------------------------------------------------------

    constant MEM_ADDR_WIDTH : positive :=
        addr_width(DEPTH);

    constant BANK_DEPTH : positive :=
        ceil_div(DEPTH, NUM_BANKS);

    constant BANK_ADDR_WIDTH : positive :=
        addr_width(BANK_DEPTH);

    constant MAX_DATA : integer :=
        2**(DATA_WIDTH - 1) - 1;

    constant MIN_DATA : integer :=
        -2**(DATA_WIDTH - 1);

    constant DATA_RANGE : positive :=
        2**DATA_WIDTH;

    constant NUM_TRIALS : positive := 100;

    ------------------------------------------------------------------------
    -- Internal types
    ------------------------------------------------------------------------

    subtype data_t is
        std_logic_vector(DATA_WIDTH - 1 downto 0);

    subtype logical_address_t is
        unsigned(MEM_ADDR_WIDTH - 1 downto 0);

    subtype bank_mask_t is
        std_logic_vector(NUM_BANKS - 1 downto 0);

    subtype packed_address_t is
        std_logic_vector(
            NUM_BANKS * BANK_ADDR_WIDTH - 1 downto 0
        );

    subtype packed_data_t is
        std_logic_vector(
            NUM_BANKS * DATA_WIDTH - 1 downto 0
        );

    type bank_address_array_t is array (
        0 to NUM_BANKS - 1
    ) of natural;

    type bank_data_array_t is array (
        0 to NUM_BANKS - 1
    ) of data_t;

    type reference_memory_t is array (
        0 to DEPTH - 1
    ) of data_t;

    ------------------------------------------------------------------------
    -- Default control values
    ------------------------------------------------------------------------

    constant NO_BANKS : bank_mask_t :=
        (others => '0');

    constant ZERO_ADDRESSES : bank_address_array_t :=
        (others => 0);

    ------------------------------------------------------------------------
    -- DUT signals
    ------------------------------------------------------------------------

    signal wr_en : std_logic := '0';

    signal wr_addr : logical_address_t :=
        (others => '0');

    signal wr_data : data_t :=
        (others => '0');

    signal rd_en : bank_mask_t :=
        (others => '0');

    signal rd_addr : packed_address_t :=
        (others => '0');

    signal rd_data : packed_data_t;

    ------------------------------------------------------------------------
    -- Test configuration identifier
    ------------------------------------------------------------------------

    function config_name return string is
    begin

        return "DEPTH=" & integer'image(DEPTH) &
               " BANKS=" & integer'image(NUM_BANKS) &
               " STYLE=" & MEM_STYLE;

    end function config_name;

    ------------------------------------------------------------------------
    -- Convert an integer to a memory word
    ------------------------------------------------------------------------

    function to_data(
        value : integer
    ) return data_t is
    begin

        return std_logic_vector(
            to_signed(value, DATA_WIDTH)
        );

    end function to_data;

    ------------------------------------------------------------------------
    -- Pack local bank addresses
    ------------------------------------------------------------------------

    function pack_addresses(
        addresses : bank_address_array_t
    ) return packed_address_t is

        variable packed_value : packed_address_t :=
            (others => '0');

    begin

        for bank in 0 to NUM_BANKS - 1 loop

            packed_value(
                (bank + 1) * BANK_ADDR_WIDTH - 1
                downto bank * BANK_ADDR_WIDTH
            ) := std_logic_vector(
                to_unsigned(
                    addresses(bank),
                    BANK_ADDR_WIDTH
                )
            );

        end loop;

        return packed_value;

    end function pack_addresses;

    ------------------------------------------------------------------------
    -- Generate deterministic test data
    ------------------------------------------------------------------------

    function generate_data(
        index : natural;
        seed  : natural
    ) return integer is
    begin

        return (
            (index * 17 + seed * 31 + 7)
            mod DATA_RANGE
        ) + MIN_DATA;

    end function generate_data;

begin

    ------------------------------------------------------------------------
    -- Device under test
    ------------------------------------------------------------------------

    dut : entity work.tpu_memory_bank
        generic map (
            DATA_WIDTH => DATA_WIDTH,
            DEPTH      => DEPTH,
            NUM_BANKS  => NUM_BANKS,
            MEM_STYLE  => MEM_STYLE
        )
        port map (
            clk_i     => clk_i,

            wr_en_i   => wr_en,
            wr_addr_i => wr_addr,
            wr_data_i => wr_data,

            rd_en_i   => rd_en,
            rd_addr_i => rd_addr,
            rd_data_o => rd_data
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
        -- Independent linear reference memory
        --------------------------------------------------------------------

        variable reference_memory : reference_memory_t;

        --------------------------------------------------------------------
        -- Expected registered read outputs
        --------------------------------------------------------------------

        variable expected_data : bank_data_array_t;

        variable expected_valid : bank_mask_t :=
            (others => '0');

        --------------------------------------------------------------------
        -- Test control variables
        --------------------------------------------------------------------

        variable active_banks : bank_mask_t :=
            (others => '0');

        variable local_addresses : bank_address_array_t :=
            (others => 0);

        variable logical_addr : natural;
        variable target_bank  : natural;
        variable target_addr  : natural;
        variable valid_rows   : natural;

        variable test_value : integer;

        --------------------------------------------------------------------
        -- Start a new test case
        --------------------------------------------------------------------

        procedure start_test(
            constant test_name : in string
        ) is
        begin

            test_count := test_count + 1;

            report "[TEST] " & config_name &
                " | " & test_name
                severity note;

        end procedure start_test;

        --------------------------------------------------------------------
        -- Compare every initialized bank output
        --------------------------------------------------------------------

        procedure check_outputs(
            constant phase_name : in string
        ) is

            variable actual_data : data_t;

        begin

            for bank in 0 to NUM_BANKS - 1 loop

                if expected_valid(bank) = '1' then

                    actual_data := rd_data(
                        (bank + 1) * DATA_WIDTH - 1
                        downto bank * DATA_WIDTH
                    );

                    check_count := check_count + 1;

                    if actual_data /=
                        expected_data(bank)
                    then

                        fail_count := fail_count + 1;

                        assert false
                            report "[FAIL] " &
                                config_name &
                                " | " & phase_name &
                                " | Bank: " &
                                integer'image(bank) &
                                " | Expected: 0x" &
                                to_hstring(
                                    expected_data(bank)
                                ) &
                                " | Received: 0x" &
                                to_hstring(actual_data)
                            severity error;

                    end if;

                end if;

            end loop;

        end procedure check_outputs;

        --------------------------------------------------------------------
        -- Apply inputs and update reference model
        --------------------------------------------------------------------

        procedure apply_cycle(
            constant write_en   : in std_logic := '0';
            constant write_addr : in natural   := 0;
            constant write_data : in integer   := 0;

            constant read_en : in bank_mask_t :=
                NO_BANKS;

            constant read_addresses :
                in bank_address_array_t :=
                ZERO_ADDRESSES
        ) is

            variable read_index : natural;

        begin

            wait until falling_edge(clk_i);

            ----------------------------------------------------------------
            -- Drive DUT inputs
            ----------------------------------------------------------------

            wr_en <= write_en;

            wr_addr <= to_unsigned(
                write_addr,
                MEM_ADDR_WIDTH
            );

            wr_data <= to_data(write_data);

            rd_en   <= read_en;
            rd_addr <= pack_addresses(read_addresses);

            ----------------------------------------------------------------
            -- Verify synchronous read behavior
            --
            -- Changing inputs must not immediately change outputs.
            ----------------------------------------------------------------

            wait for 1 ns;

            check_outputs("Before rising edge");

            ----------------------------------------------------------------
            -- Wait for the active clock edge
            ----------------------------------------------------------------

            wait until rising_edge(clk_i);

            ----------------------------------------------------------------
            -- Reference read operation
            --
            -- Read old memory contents before applying the write.
            -- This models READ_FIRST behavior.
            ----------------------------------------------------------------

            for bank in 0 to NUM_BANKS - 1 loop

                if read_en(bank) = '1' then

                    read_index :=
                        read_addresses(bank) *
                        NUM_BANKS + bank;

                    assert read_index < DEPTH
                        report "Invalid reference read address"
                        severity failure;

                    expected_data(bank) :=
                        reference_memory(read_index);

                    expected_valid(bank) := '1';

                end if;

            end loop;

            ----------------------------------------------------------------
            -- Reference write operation
            ----------------------------------------------------------------

            if write_en = '1' then

                assert write_addr < DEPTH
                    report "Invalid reference write address"
                    severity failure;

                reference_memory(write_addr) :=
                    to_data(write_data);

            end if;

            ----------------------------------------------------------------
            -- Allow DUT signal updates to propagate
            ----------------------------------------------------------------

            wait for 1 ns;

            check_outputs("After rising edge");

        end procedure apply_cycle;

        --------------------------------------------------------------------
        -- Write one logical memory element
        --------------------------------------------------------------------

        procedure write_word(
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
        -- Read one logical memory element
        --------------------------------------------------------------------

        procedure read_word(
            constant address : in natural
        ) is

            variable bank_index : natural;

            variable enables : bank_mask_t :=
                (others => '0');

            variable addresses : bank_address_array_t :=
                (others => 0);

        begin

            assert address < DEPTH
                report "Invalid logical read address"
                severity failure;

            bank_index := address mod NUM_BANKS;

            enables(bank_index) := '1';

            addresses(bank_index) :=
                address / NUM_BANKS;

            apply_cycle(
                read_en        => enables,
                read_addresses => addresses
            );

        end procedure read_word;

        --------------------------------------------------------------------
        -- Read one local row across all valid banks
        --------------------------------------------------------------------

        procedure read_bank_row(
            constant row : in natural
        ) is

            variable enables : bank_mask_t :=
                (others => '0');

            variable addresses : bank_address_array_t :=
                (others => 0);

        begin

            for bank in 0 to NUM_BANKS - 1 loop

                if row * NUM_BANKS + bank < DEPTH then

                    enables(bank) := '1';
                    addresses(bank) := row;

                end if;

            end loop;

            apply_cycle(
                read_en        => enables,
                read_addresses => addresses
            );

        end procedure read_bank_row;

        --------------------------------------------------------------------
        -- Read the entire logical memory in parallel
        --------------------------------------------------------------------

        procedure read_all_memory is
        begin

            for row in 0 to BANK_DEPTH - 1 loop

                read_bank_row(row);

            end loop;

        end procedure read_all_memory;

    begin

        report "========================================"
            severity note;

        report "Starting memory bank tests: " &
            config_name
            severity note;

        --------------------------------------------------------------------
        -- TC01: Initialize the entire logical memory
        --------------------------------------------------------------------

        start_test("TC01 - Memory initialization");

        for address in 0 to DEPTH - 1 loop

            write_word(
                address,
                generate_data(address, 0)
            );

        end loop;

        --------------------------------------------------------------------
        -- TC02: Individual logical address reads
        --------------------------------------------------------------------

        start_test("TC02 - Individual logical reads");

        for address in 0 to DEPTH - 1 loop

            read_word(address);

        end loop;

        --------------------------------------------------------------------
        -- TC03: Parallel bank reads
        --------------------------------------------------------------------

        start_test("TC03 - Parallel bank reads");

        read_all_memory;

        --------------------------------------------------------------------
        -- TC04: Independent local read addresses
        --------------------------------------------------------------------

        start_test("TC04 - Independent read addresses");

        for trial in 0 to BANK_DEPTH - 1 loop

            active_banks    := NO_BANKS;
            local_addresses := ZERO_ADDRESSES;

            for bank in 0 to NUM_BANKS - 1 loop

                if bank < DEPTH then

                    valid_rows :=
                        (DEPTH - 1 - bank) /
                        NUM_BANKS + 1;

                    local_addresses(bank) :=
                        (trial + bank) mod valid_rows;

                    active_banks(bank) := '1';

                end if;

            end loop;

            apply_cycle(
                read_en        => active_banks,
                read_addresses => local_addresses
            );

        end loop;

        --------------------------------------------------------------------
        -- TC05: Data overwrite
        --------------------------------------------------------------------

        start_test("TC05 - Data overwrite");

        for address in 0 to DEPTH - 1 loop

            write_word(
                address,
                generate_data(address, 1)
            );

        end loop;

        read_all_memory;

        --------------------------------------------------------------------
        -- TC06: Write enable disabled
        --------------------------------------------------------------------

        start_test("TC06 - Write enable disabled");

        for address in 0 to DEPTH - 1 loop

            apply_cycle(
                write_en   => '0',
                write_addr => address,
                write_data => MAX_DATA
            );

        end loop;

        read_all_memory;

        --------------------------------------------------------------------
        -- TC07: Individual bank read enable
        --------------------------------------------------------------------

        start_test("TC07 - Individual bank read enable");

        for bank in 0 to NUM_BANKS - 1 loop

            if bank < DEPTH then

                active_banks    := NO_BANKS;
                local_addresses := ZERO_ADDRESSES;

                active_banks(bank) := '1';

                local_addresses(bank) :=
                    (DEPTH - 1 - bank) / NUM_BANKS;

                apply_cycle(
                    read_en        => active_banks,
                    read_addresses => local_addresses
                );

            end if;

        end loop;

        --------------------------------------------------------------------
        -- TC08: Registered output retention
        --------------------------------------------------------------------

        start_test("TC08 - Output retention");

        read_bank_row(0);

        for trial in 0 to 4 loop

            local_addresses :=
                (others => trial mod BANK_DEPTH);

            apply_cycle(
                read_en        => NO_BANKS,
                read_addresses => local_addresses
            );

        end loop;

        --------------------------------------------------------------------
        -- TC09: Synchronous read
        --
        -- apply_cycle checks outputs both before and after the
        -- rising edge.
        --------------------------------------------------------------------

        start_test("TC09 - Synchronous read");

        for address in 0 to DEPTH - 1 loop

            read_word(address);

        end loop;

        --------------------------------------------------------------------
        -- TC10: Simultaneous read and write
        --
        -- Use different banks whenever possible.
        --------------------------------------------------------------------

        start_test("TC10 - Simultaneous read and write");

        if DEPTH > 1 then

            target_addr := 1;
            target_bank := target_addr mod NUM_BANKS;

            active_banks    := NO_BANKS;
            local_addresses := ZERO_ADDRESSES;

            active_banks(target_bank) := '1';

            local_addresses(target_bank) :=
                target_addr / NUM_BANKS;

            apply_cycle(
                write_en       => '1',
                write_addr     => 0,
                write_data     => generate_data(0, 3),
                read_en        => active_banks,
                read_addresses => local_addresses
            );

            read_word(0);
            read_word(target_addr);

        else

            report "[SKIP] Independent addresses unavailable"
                severity note;

        end if;

        --------------------------------------------------------------------
        -- TC11: Same-address READ_FIRST collision
        --------------------------------------------------------------------

        start_test("TC11 - Read-first collision");

        for address in 0 to DEPTH - 1 loop

            write_word(address, MIN_DATA);

            target_bank := address mod NUM_BANKS;

            active_banks    := NO_BANKS;
            local_addresses := ZERO_ADDRESSES;

            active_banks(target_bank) := '1';

            local_addresses(target_bank) :=
                address / NUM_BANKS;

            -- The output must receive the old value.

            apply_cycle(
                write_en       => '1',
                write_addr     => address,
                write_data     => MAX_DATA,
                read_en        => active_banks,
                read_addresses => local_addresses
            );

            -- The next read must receive the new value.

            read_word(address);

        end loop;

        --------------------------------------------------------------------
        -- TC12: Logical memory boundaries
        --------------------------------------------------------------------

        start_test("TC12 - Logical memory boundaries");

        write_word(0, generate_data(0, 5));
        read_word(0);

        write_word(
            DEPTH - 1,
            generate_data(DEPTH - 1, 6)
        );

        read_word(DEPTH - 1);

        --------------------------------------------------------------------
        -- TC13: Signed arithmetic boundaries
        --------------------------------------------------------------------

        start_test("TC13 - Signed data boundaries");

        for address in 0 to DEPTH - 1 loop

            write_word(address, MIN_DATA);
            read_word(address);

            write_word(address, MAX_DATA);
            read_word(address);

            write_word(address, 0);
            read_word(address);

        end loop;

        --------------------------------------------------------------------
        -- TC14: Deterministic reference model comparison
        --------------------------------------------------------------------

        start_test("TC14 - Reference model comparison");

        for trial in 0 to NUM_TRIALS - 1 loop

            logical_addr :=
                (trial * 7 + 3) mod DEPTH;

            test_value :=
                generate_data(logical_addr, trial);

            active_banks    := NO_BANKS;
            local_addresses := ZERO_ADDRESSES;

            for bank in 0 to NUM_BANKS - 1 loop

                if bank < DEPTH then

                    valid_rows :=
                        (DEPTH - 1 - bank) /
                        NUM_BANKS + 1;

                    local_addresses(bank) :=
                        (trial * 3 + bank * 5)
                        mod valid_rows;

                    if (trial + bank) mod 3 /= 0 then

                        active_banks(bank) := '1';

                    end if;

                end if;

            end loop;

            if trial mod 4 = 0 then

                apply_cycle(
                    write_en       => '0',
                    write_addr     => logical_addr,
                    write_data     => test_value,
                    read_en        => active_banks,
                    read_addresses => local_addresses
                );

            else

                apply_cycle(
                    write_en       => '1',
                    write_addr     => logical_addr,
                    write_data     => test_value,
                    read_en        => active_banks,
                    read_addresses => local_addresses
                );

            end if;

        end loop;

        --------------------------------------------------------------------
        -- TC15: Complete final memory verification
        --------------------------------------------------------------------

        start_test("TC15 - Final memory verification");

        read_all_memory;

        --------------------------------------------------------------------
        -- Disable all memory operations
        --------------------------------------------------------------------

        apply_cycle;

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
            report "MEMORY BANK CONFIGURATION FAILED: " &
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

entity tb_tpu_memory_bank is
end entity tb_tpu_memory_bank;


architecture sim of tb_tpu_memory_bank is

    ------------------------------------------------------------------------
    -- Testbench configuration
    ------------------------------------------------------------------------

    constant CLK_PERIOD : time := 10 ns;
    constant TIMEOUT    : time := 50 us;

    constant NUM_CONFIGS : positive := 10;

    ------------------------------------------------------------------------
    -- Memory configurations
    ------------------------------------------------------------------------

    type positive_array_t is array (
        natural range <>
    ) of positive;

    constant DEPTH_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (16, 16, 15, 17, 32, 4, 3, 15, 15, 15);

    constant BANK_CONFIGS :
        positive_array_t(0 to NUM_CONFIGS - 1) :=
        (1, 2, 4, 5, 8, 4, 4, 4, 4, 4);

    ------------------------------------------------------------------------
    -- Memory style selection
    ------------------------------------------------------------------------

    function get_mem_style(
        index : natural
    ) return string is
    begin

        case index is

            when 0 => return "auto";
            when 1 => return "block";
            when 2 => return "distributed";
            when 3 => return "registers";
            when 4 => return "auto";
            when 5 => return "block";
            when 6 => return "distributed";
            when 7 => return "block";
            when 8 => return "registers";
            when 9 => return "auto";

            when others =>
                return DEFAULT_MEM_STYLE;

        end case;

    end function get_mem_style;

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
    -- Generate all test configurations
    ------------------------------------------------------------------------

    gen_tests : for i in 0 to NUM_CONFIGS - 1 generate

        test_inst : entity work.tpu_memory_bank_test
            generic map (
                DATA_WIDTH => DEFAULT_DATA_WIDTH,
                DEPTH      => DEPTH_CONFIGS(i),
                NUM_BANKS  => BANK_CONFIGS(i),
                MEM_STYLE  => get_mem_style(i)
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
            report "MEMORY BANK TESTBENCH TIMEOUT"
            severity failure;

        report "========================================"
            severity note;

        report "All memory bank configurations passed"
            severity note;

        report "Configurations tested: " &
            integer'image(NUM_CONFIGS)
            severity note;

        report "Total test cases: " &
            integer'image(NUM_CONFIGS * 15)
            severity note;

        report "========================================"
            severity note;

        report "ALL TPU MEMORY BANK TESTS PASSED"
            severity note;

        sim_done <= true;

        wait;

    end process supervisor_proc;

end architecture sim;