--------------------------------------------------------------------------------
-- Function: test bench of the VDU alone (Custom_6560): captures a complete
-- VGA frame.
--
-- * The VDU is instantiated alone, with a memory model that has the same
--   latency as the Block RAMs of Top_Level (registered read, one 50 MHz clock).
-- * After the reset, the bench writes the VIC registers with the values of
--   the unexpanded NTSC KERNAL (screen at $1E00, color RAM at $9600,
--   characters at $8000).
-- * The screen ($1E00) holds the cell number modulo 64: '@', 'A', 'B'...
-- * The color RAM of cell n holds:
--     bits 2-0 = n mod 8           : character colors 0..7, one after the other
--     bit 3    = (n / 64) mod 2    : multicolor for the cells 64..127,
--                                    192..255, 320..383 and 448..505
--   so that every character code (0..63) is displayed both in high
--   resolution and in multicolor.
-- * CRE = $80: auxiliary color orange (8), a color used nowhere else, so
--   that the 4 multicolor pairs give 4 different colors (except in the
--   cells of color 1, white like the background).
-- * The frame (800 x 525, blanking included) is written to frame.txt:
--   one line per HSYNC, one rgb sample (12-bit hex) per 50 MHz clock,
--   in the order red & green & blue of the VDU ports.
--   render.py turns it into a picture, check_vdu.py compares it with the
--   expected one.
--------------------------------------------------------------------------------
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
use std.textio.all;
entity tb_vdu is end;
architecture sim of tb_vdu is
  type rom_t is array(0 to 4095) of std_logic_vector(7 downto 0);
  impure function load_rom return rom_t is
    file fh : text open read_mode is "characters.mem"; variable l : line; variable r : rom_t;
  begin
    for i in r'range loop readline(fh, l); hread(l, r(i)); end loop; return r;
  end;
  constant ROM : rom_t := load_rom;

  -- Registers written after the reset (unexpanded NTSC KERNAL values)
  type reg_init_t is array(0 to 15) of std_logic_vector(7 downto 0);
  constant REG_INIT : reg_init_t := (x"05", x"19", x"96", x"2E", x"00", x"F0", x"00", x"00",
                                     x"00", x"00", x"00", x"00", x"00", x"00", x"80", x"1B");

  signal Clk     : std_logic := '0';
  signal Rst     : std_logic := '1';
  signal RW_n    : std_logic := '1';
  signal A_Reg   : std_logic_vector(3 downto 0) := x"0";
  signal D_Reg   : std_logic_vector(7 downto 0) := x"00";
  signal A_Mem   : std_logic_vector(13 downto 0);
  signal Q_Mem   : std_logic_vector(7 downto 0) := x"00";
  signal Q_Col   : std_logic_vector(3 downto 0) := x"0";
  signal r, g, b : std_logic_vector(3 downto 0);
  signal rgbv    : std_logic_vector(11 downto 0);
  signal HS, VS, P01 : std_logic;
  signal Q_Reg_o : std_logic_vector(7 downto 0);
  function hx(v : std_logic_vector) return string is
    constant d : string := "0123456789ABCDEF"; variable s : string(1 to v'length/4);
  begin
    for i in s'range loop s(i) := d(to_integer(unsigned(v(v'length-4*(i-1)-1 downto v'length-4*i)))+1); end loop;
    return s;
  end;
begin
  Clk  <= not Clk after 10 ns;              -- 50 MHz
  rgbv <= r & g & b;

  U : entity work.Custom_6560
    port map (Clk => Clk, Rst => Rst, RW_n => RW_n, Q_Color_i => Q_Col,
              A_Register_i => A_Reg, Q_Mem_i => Q_Mem, Q_Register_i => D_Reg, P01 => P01,
              h_sync_n => HS, v_sync_n => VS, red => r, green => g, blue => b,
              Q_Register_o => Q_Reg_o, A_Mem => A_Mem);

  -- Reset, then register writes (RW_n = '0' = write, as from the decoder)
  process
  begin
    Rst <= '1';
    wait for 200 ns;
    wait until rising_edge(Clk);
    Rst <= '0';
    for i in 0 to 15 loop
      wait until rising_edge(Clk);
      A_Reg <= std_logic_vector(to_unsigned(i, 4));
      D_Reg <= REG_INIT(i);
      RW_n  <= '0';
      wait until rising_edge(Clk);
      RW_n  <= '1';
    end loop;
    wait;
  end process;

  -- Memory seen by the VIC: registered read (Block RAM)
  --   A13 = 0 : character ROM ($8000), A13 = 1 : RAM ($0000-$1FFF)
  process(Clk)
    variable a : integer;
  begin
    if rising_edge(Clk) then
      a := to_integer(unsigned(A_Mem));
      if A_Mem(13) = '0' then
        Q_Mem <= ROM(a mod 4096);
      elsif a >= 16#3E00# then
        Q_Mem <= std_logic_vector(to_unsigned((a - 16#3E00#) mod 64, 8));
      else
        Q_Mem <= x"20";
      end if;
      -- Color RAM: cell n = a mod 512 (screen at VIC $3E00 = 31 x 512);
      -- bit 3 = multicolor one block of 64 cells out of two, bits 2-0 = n mod 8
      Q_Col <= std_logic_vector(to_unsigned(((a mod 512) / 64 mod 2) * 8 + a mod 8, 4));
    end if;
  end process;

  -- Captures the 2nd frame (the 1st one may start before the register writes)
  process
    file fo : text open write_mode is "frame.txt";
    variable l : line; variable hs_d : std_logic := '1'; variable started : boolean := false;
    variable n : integer := 0;
  begin
    wait until falling_edge(VS);
    wait until falling_edge(VS);
    loop
      wait until rising_edge(Clk);
      if HS = '0' and hs_d = '1' then
        if started then writeline(fo, l); n := n + 1; end if;
        started := true;
      end if;
      hs_d := HS;
      if started then write(l, hx(rgbv)); end if;
      exit when n >= 526;
    end loop;
    report "Frame captured in frame.txt";
    std.env.finish;
  end process;
end;
