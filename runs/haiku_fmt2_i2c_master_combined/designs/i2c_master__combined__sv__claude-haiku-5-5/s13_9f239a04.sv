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

  typedef enum logic [1:0] {ST_WAIT, ST_START, ST_BYTE, ST_STOP} st_t;

  st_t         st;
  logic [1:0]  qph;
  logic [3:0]  bitn;
  logic [15:0] tmr;
  logic [15:0] prer;
  logic        en, ien, hold, tip, al, irq_if, busy, rxack;
  logic [7:0]  txr, rxr, tsr, rsr;
  logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        scl_q, sda_q, scl_d, sda_d;
  logic        access, accept, tick, wait_stretch, adv;
  logic        start_seen, stop_seen, arb_bit, arb_stop, lost;
  logic [7:0]  rd_mux;

  // ---------------- combinational decode ----------------
  always_comb begin
    access       = cyc_i && stb_i && !ack_o;
    accept       = access && we_i && (adr_i == 3'd4) && en && (st == ST_WAIT) &&
                   (dat_i[6] || dat_i[5] || dat_i[4]);
    tick         = (tmr == prer);
    wait_stretch = (st != ST_WAIT) && (qph == 2'd1) && !scl_i;
    adv          = (st != ST_WAIT) && !wait_stretch && tick;

    start_seen = scl_i && scl_q && !sda_i && sda_q;
    stop_seen  = scl_i && scl_q && sda_i && !sda_q;
    arb_bit    = (st == ST_BYTE) && (qph == 2'd2) && sda_o && !sda_i && scl_i &&
                 ((!cmd_rd && (bitn != 4'd8)) || (cmd_rd && (bitn == 4'd8)));
    arb_stop   = ((st == ST_START) || (st == ST_BYTE)) && stop_seen;
    lost       = arb_bit || arb_stop;

    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b0, tip, irq_if};
      default: rd_mux = 8'h00;
    endcase
  end

  // ---------------- bus line next values ----------------
  always_comb begin
    scl_d = scl_o;
    sda_d = sda_o;
    case (st)
      ST_START: begin
        case (qph)
          2'd0: begin scl_d = 1'b0; sda_d = 1'b1; end
          2'd1: begin scl_d = 1'b1; sda_d = 1'b1; end
          2'd2: begin scl_d = 1'b1; sda_d = 1'b0; end
          default: begin scl_d = 1'b0; sda_d = 1'b0; end
        endcase
      end
      ST_BYTE: begin
        case (qph)
          2'd0: begin
            scl_d = 1'b0;
            if (cmd_rd)
              sda_d = (bitn == 4'd8) ? cmd_ack : 1'b1;
            else
              sda_d = (bitn == 4'd8) ? 1'b1 : tsr[7];
          end
          2'd1: scl_d = 1'b1;
          2'd2: scl_d = 1'b1;
          default: scl_d = 1'b0;
        endcase
      end
      ST_STOP: begin
        case (qph)
          2'd0: begin scl_d = 1'b0; sda_d = 1'b0; end
          2'd1: begin scl_d = 1'b1; sda_d = 1'b0; end
          default: begin scl_d = 1'b1; sda_d = 1'b1; end
        endcase
      end
      default: ;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      tsr    <= 8'h00;
      rsr    <= 8'h00;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      tip    <= 1'b0;
      al     <= 1'b0;
      irq_if <= 1'b0;
      busy   <= 1'b0;
      rxack  <= 1'b0;
      hold   <= 1'b0;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      st     <= ST_WAIT;
      qph    <= 2'd0;
      bitn   <= 4'd0;
      tmr    <= 16'd0;
      scl_q  <= 1'b1;
      sda_q  <= 1'b1;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
    end else begin
      ack_o  <= access;
      scl_q  <= scl_i;
      sda_q  <= sda_i;
      scl_o  <= scl_d;
      sda_o  <= sda_d;
      inta_o <= irq_if & ien;

      if (start_seen)      busy <= 1'b1;
      else if (stop_seen)  busy <= 1'b0;

      // register bus writes / reads
      if (access) begin
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
            3'd3: txr <= dat_i;
            3'd4: if (dat_i[0]) irq_if <= 1'b0;
            default: ;
          endcase
        end else begin
          dat_o <= rd_mux;
        end
      end

      // timer: counts P cycles per quarter, held while waiting for scl_i
      tmr <= 16'd0;
      if ((st != ST_WAIT) && !wait_stretch && !tick)
        tmr <= tmr + 16'd1;

      if (accept) begin
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        tsr     <= txr;
        if (dat_i[5] || dat_i[4]) tip <= 1'b1;
        if (dat_i[7]) al <= 1'b0;
        bitn <= 4'd0;
        if (dat_i[7]) begin
          st  <= ST_START;
          qph <= hold ? 2'd0 : 2'd1;
        end else if (dat_i[5] || dat_i[4]) begin
          st  <= ST_BYTE;
          qph <= 2'd0;
        end else begin
          st  <= ST_STOP;
          qph <= 2'd0;
        end
      end else if (lost) begin
        al     <= 1'b1;
        irq_if <= 1'b1;
        tip    <= 1'b0;
        hold   <= 1'b0;
        st     <= ST_WAIT;
        qph    <= 2'd0;
        scl_o  <= 1'b1;
        sda_o  <= 1'b1;
      end else if (st != ST_WAIT) begin
        if (adv) begin
          case (st)
            ST_START: begin
              if (qph == 2'd3) begin
                hold <= 1'b1;
                if (cmd_rd || cmd_wr) begin
                  st   <= ST_BYTE;
                  qph  <= 2'd0;
                  bitn <= 4'd0;
                end else if (cmd_sto) begin
                  st  <= ST_STOP;
                  qph <= 2'd0;
                end else begin
                  st     <= ST_WAIT;
                  tip    <= 1'b0;
                  irq_if <= 1'b1;
                end
              end else begin
                qph <= qph + 2'd1;
              end
            end

            ST_BYTE: begin
              case (qph)
                2'd0: qph <= 2'd1;
                2'd1: qph <= 2'd2;
                2'd2: begin
                  if ((bitn != 4'd8) && cmd_rd)
                    rsr <= {rsr[6:0], sda_i};
                  if ((bitn == 4'd8) && cmd_wr)
                    rxack <= sda_i;
                  qph <= 2'd3;
                end
                default: begin
                  if (bitn == 4'd8) begin
                    if (cmd_rd) rxr <= rsr;
                    if (cmd_sto) begin
                      st  <= ST_STOP;
                      qph <= 2'd0;
                    end else begin
                      st     <= ST_WAIT;
                      hold   <= 1'b1;
                      tip    <= 1'b0;
                      irq_if <= 1'b1;
                    end
                  end else begin
                    bitn <= bitn + 4'd1;
                    qph  <= 2'd0;
                    if (cmd_wr) tsr <= {tsr[6:0], 1'b0};
                  end
                end
              endcase
            end

            ST_STOP: begin
              case (qph)
                2'd0: qph <= 2'd1;
                2'd1: qph <= 2'd2;
                default: begin
                  st     <= ST_WAIT;
                  hold   <= 1'b0;
                  tip    <= 1'b0;
                  irq_if <= 1'b1;
                  qph    <= 2'd0;
                end
              endcase
            end

            default: ;
          endcase
        end
      end
    end
  end

endmodule
