--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tb_tpu_benchmark.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-12
-- Description : Parameterized functional and latency benchmark.
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : GHDL
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.tpu_pkg.all;

entity tb_tpu_benchmark is
    generic (
        M : positive := DEFAULT_M;
        N : positive := DEFAULT_N;
        P : positive := DEFAULT_P;
        DATA_WIDTH : positive := DEFAULT_DATA_WIDTH;
        DSP_COUNT : positive := DEFAULT_DSP_COUNT;
        PARALLELISM : positive := DEFAULT_PARALLELISM;
        NUM_BANKS : positive := DSP_COUNT;
        A_MEM_STYLE : string := DEFAULT_MEM_STYLE;
        B_MEM_STYLE : string := DEFAULT_MEM_STYLE;
        C_MEM_STYLE : string := DEFAULT_MEM_STYLE
    );
end entity;

architecture sim of tb_tpu_benchmark is
    function max_int(a, b : natural) return natural is
    begin
        if a > b then return a; else return b; end if;
    end function;
    constant ACC_WIDTH : positive := accumulator_width(DATA_WIDTH, N);
    constant LOAD_CYCLES : positive := max_int(M*N, N*P);
    constant BATCHES : positive := ceil_div(M*P, PARALLELISM);
    constant IDEAL_CYCLES : positive := BATCHES +
        2*BATCHES*ceil_div(N, max_int(1, DSP_COUNT/PARALLELISM)) + M*P;
    constant MAX_CYCLES : positive := BATCHES + 2*M*N*P + M*P;
    signal clk : std_logic := '0';
    signal rst, start, a_we, b_we, c_re : std_logic := '0';
    signal busy, done : std_logic;
    signal cycles : unsigned(31 downto 0);
    signal aa : unsigned(addr_width(M*N)-1 downto 0) := (others => '0');
    signal ba : unsigned(addr_width(N*P)-1 downto 0) := (others => '0');
    signal ca : unsigned(addr_width(M*P)-1 downto 0) := (others => '0');
    signal ad, bd : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
    signal cd : std_logic_vector(ACC_WIDTH-1 downto 0);
    type matrix_t is array(natural range <>, natural range <>) of integer;
begin
    clk <= not clk after 5 ns;
    dut : entity work.TPU_top
        generic map (M=>M, N=>N, P=>P, DATA_WIDTH=>DATA_WIDTH,
            ACC_WIDTH=>ACC_WIDTH, DSP_COUNT=>DSP_COUNT,
            PARALLELISM=>PARALLELISM, NUM_BANKS=>NUM_BANKS,
            A_MEM_STYLE=>A_MEM_STYLE, B_MEM_STYLE=>B_MEM_STYLE,
            C_MEM_STYLE=>C_MEM_STYLE)
        port map (clk_i=>clk, rst_i=>rst, start_i=>start,
            busy_o=>busy, done_o=>done, cycle_count_o=>cycles,
            a_wr_en_i=>a_we, a_wr_addr_i=>aa, a_wr_data_i=>ad,
            b_wr_en_i=>b_we, b_wr_addr_i=>ba, b_wr_data_i=>bd,
            c_rd_en_i=>c_re, c_rd_addr_i=>ca, c_rd_data_o=>cd);

    stimulus : process
        variable a : matrix_t(0 to M-1, 0 to N-1);
        variable b : matrix_t(0 to N-1, 0 to P-1);
        variable expected : integer;
        variable observed, baseline : natural := 0;
        procedure tick is
        begin
            wait until rising_edge(clk);
            wait for 1 ns;
        end procedure;
    begin
        assert DATA_WIDTH = 8 report "Benchmark supports INT8 only" severity failure;
        assert DSP_COUNT mod PARALLELISM = 0 severity failure;
        rst <= '1';
        tick;
        wait until falling_edge(clk);
        rst <= '0';
        tick;
        -- Two independent input patterns, same expected execution latency.
        for trial in 0 to 1 loop
            for i in 0 to M-1 loop
                for k in 0 to N-1 loop
                    a(i,k) := (i*17+k*13+trial*31+7) mod 256 - 128;
                end loop;
            end loop;
            for k in 0 to N-1 loop
                for j in 0 to P-1 loop
                    b(k,j) := (k*19+j*7+trial*23+11) mod 256 - 128;
                end loop;
            end loop;
            for addr in 0 to LOAD_CYCLES-1 loop
                wait until falling_edge(clk);
                a_we <= '0'; b_we <= '0';
                if addr < M*N then
                    a_we <= '1'; aa <= to_unsigned(addr, aa'length);
                    ad <= std_logic_vector(to_signed(a(addr/N,addr mod N), DATA_WIDTH));
                end if;
                if addr < N*P then
                    b_we <= '1'; ba <= to_unsigned(addr, ba'length);
                    bd <= std_logic_vector(to_signed(b(addr/P,addr mod P), DATA_WIDTH));
                end if;
                tick;
            end loop;
            wait until falling_edge(clk);
            a_we <= '0'; b_we <= '0'; start <= '1';
            tick;
            assert busy = '1' and done = '0' report "Start not accepted" severity failure;
            wait until falling_edge(clk);
            start <= '0';
            observed := 0;
            while done /= '1' loop
                assert busy = '1' report "Unexpected idle" severity failure;
                tick;
                observed := observed + 1;
                assert observed <= MAX_CYCLES report "Execution timeout" severity failure;
            end loop;
            assert busy = '0' severity failure;
            assert not is_x(std_logic_vector(cycles)) severity failure;
            assert cycles = to_unsigned(observed, 32) report "Cycle counter mismatch" severity failure;
            assert observed >= IDEAL_CYCLES severity failure;
            if trial = 0 then baseline := observed;
            else assert baseline = observed report "Data-dependent latency" severity failure;
            end if;
            for i in 0 to M-1 loop
                for j in 0 to P-1 loop
                    expected := 0;
                    for k in 0 to N-1 loop
                        expected := expected + a(i,k)*b(k,j);
                    end loop;
                    wait until falling_edge(clk);
                    c_re <= '1'; ca <= to_unsigned(i*P+j, ca'length);
                    tick;
                    assert not is_x(cd) and cd = std_logic_vector(to_signed(expected, ACC_WIDTH))
                        report "Incorrect C(" & integer'image(i) & "," & integer'image(j) & ")" severity failure;
                end loop;
            end loop;
            wait until falling_edge(clk);
            c_re <= '0';
            tick;
        end loop;
        report "BENCHMARK_CSV," & integer'image(baseline) & "," &
            integer'image(LOAD_CYCLES) & "," & integer'image(M*P) & "," &
            integer'image(IDEAL_CYCLES) & "," & integer'image(M*N*P);
        report "ALL TPU BENCHMARK TESTS PASSED";
        finish;
        wait;
    end process;
end architecture;
