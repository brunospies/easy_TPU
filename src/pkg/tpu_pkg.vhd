--------------------------------------------------------------------------------
-- Project     : easy_TPU
-- File        : tpu_pkg.vhd
-- Author      : Bruno Spies
-- Created     : 2026-12-10
--
-- Description :
--   Common configuration parameters, type definitions and utility
--   functions for the parameterizable matrix multiplication accelerator.
--
-- Target      : Xilinx Artix-7
-- Standard    : VHDL-2008
-- Tools       : Vivado 2025.2 / GHDL
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package tpu_pkg is

    ----------------------------------------------------------------
    -- Matrix dimensions
    ----------------------------------------------------------------

    constant DEFAULT_M : positive := 4;
    constant DEFAULT_N : positive := 4;
    constant DEFAULT_P : positive := 4;

    ----------------------------------------------------------------
    -- Numeric representation
    ----------------------------------------------------------------

    constant DEFAULT_DATA_WIDTH : positive := 8;

    ----------------------------------------------------------------
    -- Hardware architecture
    ----------------------------------------------------------------

    constant DEFAULT_DSP_COUNT   : positive := 4;
    constant DEFAULT_PARALLELISM : positive := 2;
    constant DEFAULT_MEM_STYLE   : string   := "auto";

    ----------------------------------------------------------------
    -- Utility functions
    ----------------------------------------------------------------

    function clog2(n : positive) return natural;

    function addr_width(depth : positive) return positive;

    function accumulator_width(
        data_width : positive;
        n          : positive
    ) return positive;

    function ceil_div(
        numerator   : positive;
        denominator : positive
    ) return positive;

end package tpu_pkg;


package body tpu_pkg is

    ----------------------------------------------------------------
    -- Ceiling of log2(n)
    ----------------------------------------------------------------

    function clog2(n : positive) return natural is
        variable value  : natural := n - 1;
        variable result : natural := 0;
    begin
        while value > 0 loop
            value  := value / 2;
            result := result + 1;
        end loop;

        return result;
    end function;

    ----------------------------------------------------------------
    -- Memory address width (minimum of one bit)
    ----------------------------------------------------------------

    function addr_width(depth : positive) return positive is
    begin
        if depth = 1 then
            return 1;
        else
            return clog2(depth);
        end if;
    end function;

    ----------------------------------------------------------------
    -- Accumulator width for signed matrix multiplication
    ----------------------------------------------------------------

    function accumulator_width(
        data_width : positive;
        n          : positive
    ) return positive is
    begin
        return 2 * data_width + clog2(n);
    end function;

    ------------------------------------------------------------------------
    -- Ceiling integer division
    ------------------------------------------------------------------------

    function ceil_div(
        numerator   : positive;
        denominator : positive
    ) return positive is
    begin
        return 1 + (numerator - 1) / denominator;
    end function ceil_div;

end package body tpu_pkg;
