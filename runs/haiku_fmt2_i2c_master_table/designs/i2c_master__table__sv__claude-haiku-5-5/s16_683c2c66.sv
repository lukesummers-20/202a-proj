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

  // ------------------------------------------------------------------
  // State machine: every state lasts one quarter of a bit period (P clk)
  // ------------------------------------------------------------------
  typedef enum logic [3:0] {
    S_IDLE,            // lines released, no bus held
    S_HOLD,            // bus held by core, SCL low, waiting for next command
    S_STA0,            // repeated START: SDA released, SCL low
    S_STA1,            // SCL released (high)
    S_STA2,            // SDA pulled low while SCL high (START)
    S_STA3,            // SCL pulled low
    S_STO0,            // SCL low, SDA low
    S_STO1,            // SCL released, SDA low
    S_STO2,            // SCL high, SDA low
    S_STO3,            // SDA released while SCL high (STOP)
    S_B0,              // bit: SCL low, data set
    S_B1,              // bit: SCL released
    S_B2,              // bit: SCL high, sample
    S_B3               // bit: SCL pulled low
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic [3:0]  bcnt;
  logic [15:0] cnt;
  logic        rxack;
  logic        busy;
  logic        al_r;
  logic        tip;
  logic        irq_if;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        sda_q, scl_q;

  logic        scl_drv, sda_drv;
  logic        data_bit;
  logic        wait_scl, counting, tick;
  logic        acc, cmd_go;
  logic        start_det, stop_det;
  logic        in_sto;
  logic        al_stop, al_bit, al_any;
  logic [7:0]  rd_mux;
  logic [7:0]  sr;

  // ------------------------------------------------------------------
  // Combinational helpers
  // ------------------------------------------------------------------
  always_comb begin
    acc = cyc_i && stb_i && !ack_o;
  end

  always_comb begin
    cmd_go = acc && (adr_i == 3'd4) && ctr[7] && !tip &&
             (dat_i[6] || dat_i[5] || dat_i[4]);
  end

  always_comb begin
    if (bcnt == 4'd8)
      data_bit = c_rd ? c_ack : 1'b1;
    else
      data_bit = c_wr ? shreg[7] : 1'b1;
  end

  always_comb begin
    case (st)
      S_IDLE: begin scl_drv = 1'b1; sda_drv = 1'b1; end
      S_HOLD: begin scl_drv = 1'b0; sda_drv = 1'b1; end
      S_STA0: begin scl_drv = 1'b0; sda_drv = 1'b1; end
      S_STA1: begin scl_drv = 1'b1; sda_drv = 1'b1; end
      S_STA2: begin scl_drv = 1'b1; sda_drv = 1'b0; end
      S_STA3: begin scl_drv = 1'b0; sda_drv = 1'b0; end
      S_STO0: begin scl_drv = 1'b0; sda_drv = 1'b0; end
      S_STO1: begin scl_drv = 1'b1; sda_drv = 1'b0; end
      S_STO2: begin scl_drv = 1'b1; sda_drv = 1'b0; end
      S_STO3: begin scl_drv = 1'b1; sda_drv = 1'b1; end
      S_B0:   begin scl_drv = 1'b0; sda_drv = data_bit; end
      S_B1:   begin scl_drv = 1'b1; sda_drv = data_bit; end
      S_B2:   begin scl_drv = 1'b1; sda_drv = data_bit; end
      S_B3:   begin scl_drv = 1'b0; sda_drv = data_bit; end
      default: begin scl_drv = 1'b1; sda_drv = 1'b1; end
    endcase
  end

  assign scl_o = scl_drv;
  assign sda_o = sda_drv;

  // Clock stretching: high-phase states wait for the bus clock to go high.
  always_comb begin
    wait_scl = scl_drv && !scl_i;
    counting = (st != S_IDLE) && (st != S_HOLD) && !wait_scl;
    tick     = counting && (cnt == prer);
  end

  // Bus condition detection on sampled lines
  always_comb begin
    start_det = sda_q && !sda_i && scl_q && scl_i;
    stop_det  = !sda_q && sda_i && scl_q && scl_i;
    in_sto    = (st == S_STO0) || (st == S_STO1) ||
                (st == S_STO2) || (st == S_STO3);
  end

  // Arbitration loss conditions
  always_comb begin
    al_stop = tip && !in_sto && stop_det;
    al_bit  = ((st == S_B1) || (st == S_B2)) && data_bit &&
              (((c_wr) && (bcnt != 4'd8)) || ((c_rd) && (bcnt == 4'd8))) &&
              scl_i && !sda_i;
    al_any  = al_stop || al_bit;
  end

  // Status register and read mux
  always_comb begin
    sr = {rxack, busy, al_r, 3'b000, tip, irq_if};
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = sr;
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = irq_if && ctr[6];
  end

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st     <= S_IDLE;
      prer   <= 16'hFFFF;
      ctr    <= 8'h00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      shreg  <= 8'h00;
      bcnt   <= 4'd0;
      cnt    <= 16'd0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al_r   <= 1'b0;
      tip    <= 1'b0;
      irq_if <= 1'b0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      sda_q  <= 1'b1;
      scl_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      // Sampled bus lines
      sda_q <= sda_i;
      scl_q <= scl_i;

      // Bus acknowledge: one cycle per access
      ack_o <= acc;

      // Bus-level START / STOP tracking
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Phase counter
      if (counting && !tick)
        cnt <= cnt + 16'd1;
      else
        cnt <= 16'd0;

      // Register bus accesses
      if (acc) begin
        dat_o <= rd_mux;
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[0])
              irq_if <= 1'b0;
            if (dat_i[7] && ctr[7])
              al_r <= 1'b0;
          end
          default: ;
        endcase
      end

      // Command acceptance
      if (cmd_go) begin
        tip   <= 1'b1;
        bcnt  <= 4'd0;
        shreg <= txr;
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        if (dat_i[7])
          st <= (st == S_HOLD) ? S_STA0 : S_STA1;
        else if (dat_i[5] || dat_i[4])
          st <= S_B0;
        else
          st <= S_STO0;
      end else if (tick) begin
        case (st)
          S_STA0: st <= S_STA1;
          S_STA1: st <= S_STA2;
          S_STA2: st <= S_STA3;
          S_STA3: begin
            if (c_rd || c_wr)
              st <= S_B0;
            else if (c_sto)
              st <= S_STO0;
            else
              st <= S_HOLD;
          end
          S_STO0: st <= S_STO1;
          S_STO1: st <= S_STO2;
          S_STO2: st <= S_STO3;
          S_STO3: begin
            st     <= S_IDLE;
            tip    <= 1'b0;
            irq_if <= 1'b1;
          end
          S_B0: st <= S_B1;
          S_B1: st <= S_B2;
          S_B2: begin
            st <= S_B3;
            if (c_rd && (bcnt != 4'd8))
              shreg <= {shreg[6:0], sda_i};
            if (c_wr && (bcnt == 4'd8))
              rxack <= sda_i;
          end
          S_B3: begin
            if (bcnt == 4'd8) begin
              if (c_rd)
                rxr <= shreg;
              bcnt <= 4'd0;
              if (c_sto) begin
                st <= S_STO0;
              end else begin
                st     <= S_HOLD;
                tip    <= 1'b0;
                irq_if <= 1'b1;
              end
            end else begin
              bcnt <= bcnt + 4'd1;
              st   <= S_B0;
              if (c_wr)
                shreg <= {shreg[6:0], 1'b0};
            end
          end
          default: ;
        endcase
      end

      // Arbitration lost: release lines, abandon command (highest priority)
      if (al_any) begin
        st     <= S_IDLE;
        tip    <= 1'b0;
        al_r   <= 1'b1;
        irq_if <= 1'b1;
      end
    end
  end

endmodule
