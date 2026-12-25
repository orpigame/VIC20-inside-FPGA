--------------------------------------------------------------------------------
-- Test bench : tb_miniuart
--
-- Function:
--   Test bench of the whole MiniUART, as it will be used in the VIC-20. A CPU
--   model reads and writes the four registers with 6502 bus cycles (49 or 50
--   clocks, data taken by the CPU on the last clock edge), and a PC model sends
--   and receives characters on the serial line (8 data, 2 stop bits).
--
--   Registers: 1 = status (bit 7 RDRF, bit 6 ORFE, bit 5 TDRE), 2 = received
--   character, 3 = character to send. Register 0 is not tested.
--
--   Tests:
--     1 AFTER_RESET   no character sent, status = 20 (ready to send)
--     2 CPU_TO_PC     16 characters, the CPU waits for TDRE before each one
--     3 PC_TO_CPU     32 characters, each one acknowledged by the CPU: the PC
--                     sends the next one only after the acknowledge
--     4 RDRF_FLAG     set by a character, kept by a status read, cleared by the
--                     read of the character
--     5 ORFE_FLAG     set by a bad stop bit, kept by a status read, cleared by
--                     the read of the character
--     6 BOTH_WAYS     the two directions at the same time
--     7 WRITE_BUSY    write during a character: ignored, TDRE comes back
--     8 STABLE_READ   Data_Out never changes during the last clock of a CPU
--                     cycle (condition of the multicycle constraint in the xdc
--                     file). A character is received at each possible position
--                     in the CPU cycle
--
--   Every check prints PASS or FAIL. The simulation stops by itself.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_miniuart is
end tb_miniuart;

architecture sim of tb_miniuart is

  constant T_CLK  : time := 20 ns;
  constant T_BIT  : time := 1 sec / 115200;
  constant STATUS   : integer := 1;
  constant RECEIVE  : integer := 2;
  constant TRANSMIT : integer := 3;

  type t_test is (AFTER_RESET, CPU_TO_PC, PC_TO_CPU, RDRF_FLAG, ORFE_FLAG, BOTH_WAYS,
                  WRITE_BUSY, STABLE_READ, FINISHED);
  type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);

  signal Test      : t_test := AFTER_RESET;

  -- Module under test
  signal Clk       : std_logic := '0';
  signal Rst_n     : std_logic := '0';
  signal Cs        : std_logic := '0';
  signal RW_n      : std_logic := '1';
  signal Addr      : std_logic_vector(1 downto 0) := "00";
  signal Data_In   : std_logic_vector(7 downto 0) := x"00";
  signal Data_Out  : std_logic_vector(7 downto 0);
  signal RX        : std_logic := '1';
  signal TX        : std_logic;

  -- CPU cycles: E = 1 during the last clock, the CPU changes on its end
  signal E         : std_logic := '0';
  signal Unstable  : natural := 0;                -- Data_Out moved during E

  -- PC receiver
  signal Pc_Got    : t_bytes(0 to 127) := (others => x"00");
  signal Pc_Nb     : natural := 0;
  signal Pc_Error  : boolean := false;

  -- PC transmitter, driven by the test sequence
  signal Pc_Go     : boolean := false;            -- toggles: sends Pc_List(0 to Pc_Count-1)
  signal Pc_List   : t_bytes(0 to 63) := (others => x"00");
  signal Pc_Count  : natural := 0;
  signal Pc_Ack    : boolean := false;            -- waits for one character after each one
  signal Pc_Stop   : std_logic := '1';
  signal Pc_Done   : boolean := true;
  signal Pc_Lost   : boolean := false;            -- no acknowledge

  signal Running   : boolean := true;

begin

  Clk <= not Clk after T_CLK/2 when Running else '0';

  UUT : entity work.MiniUART
    port map ( Rst_n    => Rst_n,
               Clk      => Clk,
               Cs       => Cs,
               RW_n     => RW_n,
               Rx       => RX,
               Addr     => Addr,
               Data_In  => Data_In,
               TX       => TX,
               Data_Out => Data_Out );

  -- CPU cycle: 49 then 50 clocks
  process(Clk)
    variable n    : natural := 0;
    variable Long : boolean := false;
  begin
    if rising_edge(Clk) then
      E <= '0';
      n := n + 1;
      if (n=48 and not Long) or (n=49 and Long) then
        E <= '1';
      end if;
      if (n=49 and not Long) or n=50 then
        n := 0; Long := not Long;
      end if;
    end if;
  end process;

  process(Data_Out)
  begin
    if (Rst_n='1' and Cs='1' and RW_n='1' and E='1' and Data_Out'event) then
      Unstable <= Unstable + 1;
    end if;
  end process;

  -- PC receiver
  process
    variable b : std_logic_vector(7 downto 0);
  begin
    wait until falling_edge(TX);
    wait for T_BIT/2;
    if (TX/='0') then Pc_Error <= true; end if;
    for i in 0 to 7 loop
      wait for T_BIT; b(i) := TX;
    end loop;
    wait for T_BIT;
    if (TX/='1') then Pc_Error <= true; end if;
    if (Pc_Nb<=Pc_Got'high) then Pc_Got(Pc_Nb) <= b; end if;
    Pc_Nb <= Pc_Nb + 1;
  end process;

  -- PC transmitter
  process
    variable f : std_logic_vector(10 downto 0);
    variable n : natural;
  begin
    wait on Pc_Go;
    Pc_Done <= false; Pc_Lost <= false;
    for i in 0 to Pc_Count-1 loop
      n := Pc_Nb;
      f := '1' & Pc_Stop & Pc_List(i) & '0';
      for k in 0 to 10 loop
        RX <= f(k); wait for T_BIT;
      end loop;
      RX <= '1';
      if Pc_Ack then
        if (Pc_Nb=n) then
          wait until Pc_Nb/=n for 40*T_BIT;
        end if;
        if (Pc_Nb/=n+1) then
          Pc_Lost <= true; exit;
        end if;
      end if;
    end loop;
    Pc_Done <= true;
  end process;

  -- CPU and sequence of the tests
  process
    variable Nb_Fail, Nb_Pass : integer := 0;
    variable Seed  : unsigned(31 downto 0) := x"0BADCAFE";
    variable d, st : std_logic_vector(7 downto 0);
    variable List  : t_bytes(0 to 63);
    variable Ok, Late : boolean;
    variable n0    : natural;

    procedure check(good : boolean; s : string) is
      variable l : line;
    begin
      if good then
        Nb_Pass := Nb_Pass + 1; write(l, "PASS  " & t_test'image(Test) & " : " & s);
      else
        Nb_Fail := Nb_Fail + 1; write(l, "FAIL  " & t_test'image(Test) & " : " & s);
      end if;
      writeline(output, l);
    end procedure;

    impure function rnd return std_logic_vector is
    begin
      Seed := resize(Seed * 1664525, 32) + 1013904223;
      return std_logic_vector(Seed(27 downto 20));
    end function;

    -- One bus cycle. Called just after the edge of the CPU clock.
    procedure bus_cycle(sel : std_logic; rw : std_logic; a : integer; d_o : std_logic_vector(7 downto 0)) is
    begin
      Cs <= sel after 4 ns; RW_n <= rw after 4 ns;
      Addr <= std_logic_vector(to_unsigned(a, 2)) after 4 ns; Data_In <= d_o after 4 ns;
      wait until rising_edge(Clk) and E='1';
      d := Data_Out;                              -- taken by the CPU on this edge
    end procedure;

    -- Cycles spent elsewhere (instruction fetch, loop)
    procedure other(n : natural) is
    begin
      for i in 1 to n loop
        bus_cycle('0', '1', i mod 4, x"FF");
      end loop;
    end procedure;

    procedure lda(a : integer) is                 -- LDA $98xx, 4 cycles
      variable v : std_logic_vector(7 downto 0);
    begin
      other(3); bus_cycle('1', '1', a, x"FF"); v := d; other(1); d := v;
    end procedure;

    procedure sta(a : integer; v : std_logic_vector(7 downto 0)) is
    begin
      other(3); bus_cycle('1', '0', a, v); other(1);
    end procedure;

    -- Waits for a bit of the status at 1, 60 bits at most
    procedure wait_status(b : integer) is
      variable T0 : time;
    begin
      T0 := now;
      loop
        lda(STATUS); st := d;
        exit when d(b)='1' or now>T0+60*T_BIT;
        other(3);
      end loop;
      Late := Late or d(b)/='1';
    end procedure;

    procedure put(v : std_logic_vector(7 downto 0)) is
    begin
      wait_status(5); sta(TRANSMIT, v);
    end procedure;

    procedure get is
    begin
      wait_status(7); lda(RECEIVE);
    end procedure;

    procedure pc_send(n : natural; ack : boolean; stop : std_logic := '1') is
    begin
      for i in 0 to n-1 loop Pc_List(i) <= List(i); end loop;
      Pc_Count <= n; Pc_Ack <= ack; Pc_Stop <= stop; Pc_Go <= not Pc_Go;
      other(2);
    end procedure;

  begin
    Late := false;
    wait for 500 ns; wait until rising_edge(Clk); Rst_n <= '1' after 3 ns;
    wait until rising_edge(Clk) and E='1';

    other(400);                                   -- more than 40 bits
    check(Pc_Nb=0 and TX='1', "no character sent by itself, " & integer'image(Pc_Nb) & " seen by the PC");
    lda(STATUS);
    check(d=x"20", "status = 20, read " & to_hstring(d));

    Test <= CPU_TO_PC; other(1); n0 := Pc_Nb; Late := false;
    for i in 0 to 15 loop
      List(i) := rnd; put(List(i));
    end loop;
    wait_status(5); other(30);
    Ok := Pc_Nb=n0+16 and not Pc_Error;
    for i in 0 to 15 loop Ok := Ok and Pc_Got(n0+i)=List(i); end loop;
    check(not Late, "TDRE comes to 1");
    check(Ok, "characters read by the PC: " & integer'image(Pc_Nb-n0) & " of 16");

    Test <= PC_TO_CPU; other(1); Late := false; Ok := true; n0 := Pc_Nb;
    for i in 0 to 31 loop List(i) := rnd; end loop;
    pc_send(32, true);
    for i in 0 to 31 loop
      get; Ok := Ok and d=List(i) and st(6)='0';
      exit when Late;
      other(40);                                  -- processing of the character
      put(x"06");
    end loop;
    other(300);
    check(Ok and not Late and Pc_Done and not Pc_Lost, "characters and acknowledges, " &
          integer'image(Pc_Nb-n0) & " of 32");

    Test <= RDRF_FLAG; other(1); Late := false;
    List(0) := x"3C"; pc_send(1, false);
    wait_status(7); lda(STATUS);
    check(d(7)='1', "RDRF still 1 after a status read");
    lda(RECEIVE); check(d=x"3C", "character = 3C, read " & to_hstring(d));
    lda(STATUS); check(d(7)='0', "RDRF = 0 after the read of the character");

    Test <= ORFE_FLAG; other(1);
    List(0) := x"A5"; pc_send(1, false, '0');
    other(300);
    lda(STATUS); check(d(6)='1', "ORFE = 1 after a bad stop bit");
    lda(STATUS); check(d(6)='1', "ORFE still 1 after a status read");
    lda(RECEIVE);
    lda(STATUS); check(d(7 downto 6)="00", "RDRF and ORFE = 0 after the read of the character");
    List(0) := x"5A"; pc_send(1, false); Late := false;
    get; check(d=x"5A" and st(6)='0' and not Late, "next character, ORFE = 0");

    Test <= BOTH_WAYS; other(1); Late := false; n0 := Pc_Nb; Ok := true;
    for i in 0 to 15 loop List(i) := rnd; end loop;
    pc_send(16, false);
    for i in 0 to 15 loop
      sta(TRANSMIT, not List(i));
      get; Ok := Ok and d=List(i);
      wait_status(5);
    end loop;
    other(100);
    for i in 0 to 15 loop Ok := Ok and Pc_Got(n0+i)=(not List(i)); end loop;
    check(Ok and not Late and Pc_Nb=n0+16, "16 characters in each direction");

    Test <= WRITE_BUSY; other(1); Late := false; n0 := Pc_Nb;
    put(x"81"); other(30); sta(TRANSMIT, x"7E");
    other(200);
    lda(STATUS);

    check(Pc_Nb=n0+1 and d(5)='1', "one character sent, TDRE = 1");

    -- A character is received at each possible position in the CPU cycle (two
    -- cycles = 99 clocks), while the CPU reads the status one cycle out of two
    Test <= STABLE_READ; other(1);
    Pc_List(0) <= x"55"; Pc_Count <= 1; Pc_Ack <= false; Pc_Stop <= '1';
    for k in 0 to 98 loop
      Pc_Go <= not Pc_Go after k * T_CLK + 5 ns;
      for i in 1 to 55 loop
        bus_cycle('1', '1', STATUS, x"FF"); other(1);
      end loop;
      bus_cycle('1', '1', RECEIVE, x"FF"); other(1);
    end loop;
    check(Unstable=0, "Data_Out changed " & integer'image(Unstable) & " time(s) during the last clock of a read");

    Test <= FINISHED; other(1);
    write(output, "tb_miniuart: " & integer'image(Nb_Pass) & " PASS, " & integer'image(Nb_Fail) & " FAIL" & LF);
    Running <= false;
    wait;
  end process;

end sim;
