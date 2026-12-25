-- Function: VDU alone (Custom_6560). Loads a memory snapshot (16 VIC registers,
-- 1 K of color RAM, 8 K of RAM) and captures one VGA frame in frame.txt.
-- probe = true also writes the raster at each VGA line (raster.txt), the P01
-- pulses (p01.txt) and the sequencer signals of line PROBE_V (seq.txt).
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
use std.textio.all;
entity tb_scene is generic (SCENE : string := "scene.txt"; PROBE : boolean := false; PROBE_V : integer := 44); end;
architecture sim of tb_scene is
  type mem_t is array(natural range <>) of std_logic_vector(7 downto 0);
  impure function load(n : string; first, size : integer) return mem_t is
    file fh : text open read_mode is n; variable l : line; variable r : mem_t(0 to size-1);
  begin
    for i in 0 to first+size-1 loop readline(fh, l); if i>=first then hread(l, r(i-first)); end if; end loop; return r;
  end;
  constant ROM  : mem_t(0 to 4095) := load("characters.mem", 0, 4096);
  constant REGS : mem_t(0 to 15)   := load(SCENE, 0, 16);
  constant COL  : mem_t(0 to 1023) := load(SCENE, 16, 1024);
  constant RAM  : mem_t(0 to 8191) := load(SCENE, 1040, 8192);
  signal Clk, Rst, RW_n : std_logic := '0';
  signal A_Reg : std_logic_vector(3 downto 0) := x"0";
  signal D_Reg, Q_Mem, Q_Reg_o : std_logic_vector(7 downto 0) := x"00";
  signal A_Mem : std_logic_vector(13 downto 0);
  signal Q_Col, r, g, b : std_logic_vector(3 downto 0) := x"0";
  signal rgbv : std_logic_vector(11 downto 0);
  signal HS, VS, P01, Tone : std_logic;
  signal run : boolean := false;
begin
  Clk <= not Clk after 10 ns; rgbv <= r & g & b;
  U : entity work.Custom_6560 port map (Clk => Clk, Rst => Rst, RW_n => RW_n, Q_Color_i => Q_Col,
      A_Register_i => A_Reg, Q_Mem_i => Q_Mem, Q_Register_i => D_Reg, P01 => P01, Tone => Tone,
      h_sync_n => HS, v_sync_n => VS, red => r, green => g, blue => b, Q_Register_o => Q_Reg_o, A_Mem => A_Mem);
  process begin
    Rst <= '1'; RW_n <= '1'; wait for 200 ns; wait until rising_edge(Clk); Rst <= '0';
    for i in 0 to 15 loop
      wait until rising_edge(Clk); A_Reg <= std_logic_vector(to_unsigned(i,4)); D_Reg <= REGS(i); RW_n <= '0';
      wait until rising_edge(Clk); RW_n <= '1';
    end loop; wait;
  end process;
  process(Clk) variable a : integer; begin
    if rising_edge(Clk) then
      a := to_integer(unsigned(A_Mem));
      if a < 8192 then Q_Mem <= ROM(a mod 4096); else Q_Mem <= RAM(a mod 8192); end if;
      Q_Col <= COL(a mod 1024)(3 downto 0);
    end if;
  end process;
  process
    file fo : text open write_mode is "frame.txt"; variable l : line;
    variable hs_d : std_logic := '1'; variable started : boolean := false; variable n : integer := 0;
  begin
    wait until falling_edge(VS); run <= true; 
    loop
      wait until rising_edge(Clk);
      if HS = '0' and hs_d = '1' then
        if started then writeline(fo, l); n := n + 1; end if; started := true;
      end if;
      hs_d := HS; if started then hwrite(l, rgbv); end if;
      exit when n >= 526;
    end loop;
    std.env.finish;
  end process;
  PRB : if PROBE generate
    alias h   is <<signal .tb_scene.U.VDU_6560.h_Count : integer range 0 to 799>>;
    alias v   is <<signal .tb_scene.U.VDU_6560.v_Count : integer range 0 to 524>>;
    alias ras is <<signal .tb_scene.U.VDU_6560.Raster : unsigned(8 downto 0)>>;
    alias en  is <<signal .tb_scene.U.VDU_6560.Clk25_En : std_logic>>;
    alias st  is <<signal .tb_scene.U.VDU_6560.State : integer range 0 to 7>>;
    alias pt  is <<signal .tb_scene.U.VDU_6560.Pointer : integer range 0 to 25>>;
    alias pix is <<signal .tb_scene.U.VDU_6560.Pixel : integer range 0 to 7>>;
    alias qc  is <<signal .tb_scene.U.VDU_6560.QCharacter : std_logic_vector(7 downto 0)>>;
    alias qd  is <<signal .tb_scene.U.VDU_6560.QColor_D : std_logic_vector(3 downto 0)>>;
    alias bo  is <<signal .tb_scene.U.VDU_6560.Border : std_logic>>;
    alias rp  is <<signal .tb_scene.U.VDU_6560.RstPhy : std_logic>>;
    signal old : unsigned(8 downto 0);
  begin
    process(Clk)
      file fr : text open write_mode is "raster.txt"; file fs : text open write_mode is "seq.txt";
      variable l : line; variable np : integer := 0;
    begin
      if rising_edge(Clk) and run then
        if P01 = '1' then np := np + 1; end if;
        if en = '1' then
          old <= ras;
          if old /= ras or rp = '1' then
            write(l, v); write(l, string'(" ")); write(l, h); write(l, string'(" ")); write(l, to_integer(ras));
            write(l, string'(" ")); write(l, std_logic'image(rp)(2)); write(l, string'(" ")); write(l, np); writeline(fr, l);
            if rp = '1' then np := 0; end if;
          end if;
          if v = PROBE_V and h < 640 then
            write(l, h); write(l, string'(" ")); write(l, st); write(l, string'(" ")); write(l, pt); write(l, string'(" "));
            write(l, pix); write(l, string'(" ")); hwrite(l, "00" & A_Mem); write(l, string'(" ")); hwrite(l, Q_Mem);
            write(l, string'(" ")); hwrite(l, qc); write(l, string'(" ")); hwrite(l, qd); write(l, string'(" "));
            write(l, std_logic'image(bo)(2)); write(l, string'(" ")); hwrite(l, rgbv); writeline(fs, l);
          end if;
        end if;
      end if;
    end process;
  end generate;
end;
