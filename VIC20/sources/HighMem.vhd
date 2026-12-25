----------------------------------------------------------------------------------
-- Module Name: HighMem - RTL
-- Target Devices: XC7A35T
--
-- Description:
--   Single memory for the upper area of the VIC-20 ($8000-$FFFF, 32 KB),
--   inferred as a dual-port Block RAM: characters, BASIC and KERNAL ROMs, and
--   the cartridge area (BLK5).
--
--   Port A : CPU   (read, write in the cartridge area only)
--   Port B : VIC   (read only: character ROM)
--
--   The color RAM ($9400-$97FF) is in a separate module (ColorRAM).
--
--   Write protection, two levels:
--     * here, only $A000-$BFFF can be written: the ROMs are protected whatever
--       the address decoding;
--     * WeA is only given by AddressDecoder when the cartridge area is unlocked
--       (bit 0 of the register $9C00). It must be locked again before a game
--       is started: some games write into their own ROM area.
--
--   The initial content is built at elaboration time from one .mem file
--   per ROM (one hexadecimal byte per line). Areas that are not loaded are
--   initialised to $FF. A cartridge loaded by the CPU is kept after a reset, until
--   the FPGA is configured again.
--
-- Dependencies: characters.mem, basic.mem, kernal.mem
--               (to be added to the Vivado project as "Memory File")
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.std_logic_textio.all;
use std.textio.all;

entity HighMem is
  port ( ClkA  : in  std_logic;                      -- Port A : CPU
         WeA   : in std_logic;                       -- Write enable, active high
         DiA   : in std_logic_vector(7 downto 0);    -- Byte written by the CPU
         AddrA : in  std_logic_vector(14 downto 0);  -- A14..A0 ($8000 + AddrA)
         DoA   : out std_logic_vector(7 downto 0);
         ClkB  : in  std_logic;                      -- Port B : VIC (read only)
         AddrB : in  std_logic_vector(14 downto 0);
         DoB   : out std_logic_vector(7 downto 0)
       );
end HighMem;

architecture RTL of HighMem is

type mem_t is array (0 to 32767) of std_logic_vector(7 downto 0);

-- Loads "size" bytes of the file "name" from the offset "base".
-- A wrong file stops the synthesis: "array index ... out of range"
impure function load(m_in : mem_t; name : string; base, size : natural) return mem_t is
  file     f  : text open read_mode is name;
  variable l  : line;
  variable b  : std_logic_vector(7 downto 0);
  variable ok : boolean;
  variable n  : natural := 0;
  variable m  : mem_t   := m_in;
begin
  while not endfile(f) loop
    readline(f, l);
    hread(l, b, ok);
    if not ok or n >= size then
      n := mem_t'length;            -- bad value, or file too long
    end if;
    m(base + n) := b;               -- the error is reported on this line
    n := n + 1;
  end loop;
  if n /= size then
    n := mem_t'length;
    m(n) := x"00";                  -- file too short: the error is reported here
  end if;
  return m;
end function;

-- Replaces some bytes. One line per byte: CPU address and value in hexadecimal
impure function patch(m_in : mem_t; name : string) return mem_t is
  file     f : text open read_mode is name;
  variable l : line;
  variable a : std_logic_vector(15 downto 0);
  variable b : std_logic_vector(7 downto 0);
  variable m : mem_t := m_in;
begin
  while not endfile(f) loop
    readline(f, l);
    hread(l, a);
    hread(l, b);
    m(to_integer(unsigned(a(14 downto 0)))) := b;
  end loop;
  return m;
end function;

--------------------------------------------------------------------------
--                     Memory map of the upper area                     --
--                                                                      --
--  Offset   CPU address      Content                                   --
--  $0000    $8000-$8FFF      Character ROM (4 KB)                      --
--  $1000    $9000-$93FF      I/O0 : VIC + VIA (not served by this RAM) --
--  $1400    $9400-$97FF      Color RAM (not served: ColorRAM module)   --
--  $1800    $9800-$9FFF      I/O2 / I/O3 (not served by this RAM)      --
--  $2000    $A000-$BFFF      BLK5 : cartridge (writable, $FF if empty) --
--  $4000    $C000-$DFFF      BASIC ROM (8 KB)                          --
--  $6000    $E000-$FFFF      KERNAL ROM (8 KB)                         --
--------------------------------------------------------------------------
impure function init_mem return mem_t is
  variable m : mem_t := (others => x"FF");
begin
  m := load(m, "characters.mem", 16#0000#, 4096);   -- $8000-$8FFF
  m := load(m, "basic.mem",      16#4000#, 8192);   -- $C000-$DFFF
  m := load(m, "kernal.mem",     16#6000#, 8192);   -- $E000-$FFFF
  -- Optional BLK5 cartridge, present from the configuration of the FPGA:
  -- m := load(m, "cart.mem",    16#2000#, 8192);   -- $A000-$BFFF
  -- m := load(m, "cart.mem",    16#2000#, 8192); 
  m := patch(m, "uart.mem");   -- UART routines, over the KERNAL
  return m;
end function;

signal mem : mem_t := init_mem;

begin

-- Port A : CPU (read, and write in the cartridge area)
process(ClkA)
begin
  if rising_edge(ClkA) then
    -- Only $A000-$BFFF can be written, the ROMs are always protected
    if(WeA='1' and AddrA(14 downto 13)="01") then
      mem(to_integer(unsigned(AddrA))) <= DiA;
    end if;
    DoA <= mem(to_integer(unsigned(AddrA)));
  end if;
end process;

-- Port B : VIC (read only)
process(ClkB)
begin
  if rising_edge(ClkB) then
    DoB <= mem(to_integer(unsigned(AddrB)));
  end if;
end process;

end RTL;
