module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [3:0] {
    S_IDLE = 4'd0,
    S_STA0 = 4'd1,   // repeated START: scl low, sda released
    S_STA1 = 4'd2,   // scl released, sda released
    S_STA2 = 4'd3,   // scl high, sda low (START)
    S_STA3 = 4'd4,   // scl low, sda low
    S_BL1  = 4'd5,   // bit low phase 1
    S_BL2  = 4'd6,   // bit low phase 2
    S_BH1  = 4'd7,   // bit high phase 1
    S_BH2  = 4'd8,   // bit high phase 2 (sample)
    S_HOLD = 4'd9,   // scl low after byte
    S_STO0 = 4'd10,  // scl low, sda low
    S_STO1 = 4'd11,  // scl high, sda low
    S_STO2 = 4'd12   // scl high, sda released (STOP)
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, txsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, ifl, held;
  logic [15:0] cnt;
  logic [3:0]  bitn;
  logic        scl_q, sda_q;
  logic        scl_v, sda_v;
  logic        drive, ready, acc, start_seen, stop_seen, arb_chk;
  logic [7:0]  rd_mux;

  assign acc        = cyc_i & stb_i & ~ack_o;
  assign drive      = (bitn == 4'd8) ? (c_ack | ~c_rd) : (c_wr ? txsh[7] : 1'b1);
  assign start_seen = scl_i & scl_q & sda_q & ~sda_i;
  assign stop_seen  = scl_i & scl_q & ~sda_q & sda_i;
  assign ready      = ~scl_v | scl_i;
  assign arb_chk    = (st == S_BH1 || st == S_BH2) && scl_i && ~sda_i &&
                      ((bitn != 4'd8 && c_wr && txsh[7]) || (bitn == 4'd8 && c_rd && c_ack));
  assign inta_o     = ifl & ien;
  assign scl_o      = scl_v;
  assign sda_o      = sda_v;

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, ifl};
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    scl_v = 1'b1;
    sda_v = 1'b1;
    case (st)
      S_IDLE: begin scl_v = ~held; sda_v = 1'b1; end
      S_STA0: begin scl_v = 1'b0; sda_v = 1'b1; end
      S_STA1: begin scl_v = 1'b1; sda_v = 1'b1; end
      S_STA2: begin scl_v = 1'b1; sda_v = 1'b0; end
      S_STA3: begin scl_v = 1'b0; sda_v = 1'b0; end
      S_BL1:  begin scl_v = 1'b0; sda_v = drive; end
      S_BL2:  begin scl_v = 1'b0; sda_v = drive; end
      S_BH1:  begin scl_v = 1'b1; sda_v = drive; end
      S_BH2:  begin scl_v = 1'b1; sda_v = drive; end
      S_HOLD: begin scl_v = 1'b0; sda_v = drive; end
      S_STO0: begin scl_v = 1'b0; sda_v = 1'b0; end
      S_STO1: begin scl_v = 1'b1; sda_v = 1'b0; end
      S_STO2: begin scl_v = 1'b1; sda_v = 1'b1; end
      default: begin scl_v = 1'b1; sda_v = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      txsh   <= 8'h00;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      ifl    <= 1'b0;
      held   <= 1'b0;
      cnt    <= 16'd0;
      bitn   <= 4'd0;
      scl_q  <= 1'b1;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      st     <= S_IDLE;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
      ack_o <= acc;

      if (acc) dat_o <= rd_mux;

      if (start_seen)     busy <= 1'b1;
      else if (stop_seen) busy <= 1'b0;

      // register bus writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) ifl <= 1'b0;
            if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
              c_sta <= dat_i[7];
              c_sto <= dat_i[6];
              c_rd  <= dat_i[5];
              c_wr  <= dat_i[4];
              c_ack <= dat_i[3];
              if (dat_i[7]) al <= 1'b0;
              if (dat_i[5] || dat_i[4]) tip <= 1'b1;
              txsh <= txr;
              bitn <= 4'd0;
              cnt  <= 16'd0;
              if (dat_i[7])
                st <= held ? S_STA0 : S_STA1;
              else if (dat_i[5] || dat_i[4])
                st <= S_BL1;
              else
                st <= S_STO0;
            end
          end
          default: ;
        endcase
      end

      // command sequencer (runs only while a command is in progress)
      if (st != S_IDLE) begin
        if ((stop_seen && st != S_STO0 && st != S_STO1 && st != S_STO2) || arb_chk) begin
          // arbitration lost: abandon command, release lines (IDLE with held=0)
          al   <= 1'b1;
          ifl  <= 1'b1;
          tip  <= 1'b0;
          held <= 1'b0;
          st   <= S_IDLE;
        end else if (ready) begin
          if (cnt == prer) begin
            cnt <= 16'd0;
            case (st)
              S_STA0: st <= S_STA1;
              S_STA1: st <= S_STA2;
              S_STA2: st <= S_STA3;
              S_STA3: begin
                st   <= S_BL1;
                held <= 1'b1;
              end
              S_BL1: st <= S_BL2;
              S_BL2: st <= S_BH1;
              S_BH1: st <= S_BH2;
              S_BH2: begin
                if (bitn != 4'd8) begin
                  if (c_rd) rxr  <= {rxr[6:0], sda_i};
                  if (c_wr) txsh <= {txsh[6:0], 1'b0};
                  bitn <= bitn + 4'd1;
                  st   <= S_BL1;
                end else begin
                  if (c_wr) rxack <= sda_i;
                  st <= S_HOLD;
                end
              end
              S_HOLD: begin
                if (c_sto) st <= S_STO0;
                else begin
                  st  <= S_IDLE;
                  tip <= 1'b0;
                  ifl <= 1'b1;
                end
              end
              S_STO0: st <= S_STO1;
              S_STO1: st <= S_STO2;
              S_STO2: begin
                st   <= S_IDLE;
                held <= 1'b0;
                tip  <= 1'b0;
                ifl  <= 1'b1;
              end
              default: st <= S_IDLE;
            endcase
          end else begin
            cnt <= cnt + 16'd1;
          end
        end
      end
    end
  end

endmodule
