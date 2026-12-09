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

  typedef enum logic [2:0] {S_IDLE, S_START, S_WBIT, S_RBIT, S_ACK, S_STOP} stage_t;
  typedef struct packed {logic sta; logic sto; logic rd; logic wr; logic ack;} cmd_t;

  // state registers
  logic [15:0] prer, n_prer;
  logic [15:0] pc, n_pc;
  logic        en, n_en;
  logic        ien, n_ien;
  logic        rxack, n_rxack;
  logic        busy, n_busy;
  logic        al, n_al;
  logic        tip, n_tip;
  logic        iflag, n_if;
  logic        held, n_held;
  logic        sda_prev;
  logic [7:0]  txr, n_txr;
  logic [7:0]  rxr, n_rxr;
  logic [7:0]  sh, n_sh;
  logic [7:0]  n_dat;
  logic [2:0]  bcnt, n_bcnt;
  logic [1:0]  ph, n_ph;
  stage_t      stage, n_stage;
  cmd_t        cmd, n_cmd;

  logic n_scl, n_sda;
  logic access, bstart, bstop, tick, lost, fin;
  logic q0v, q2v;
  logic [7:0] rmux;

  // read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = {en, ien, 6'b0};
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rmux = 8'h00;
    endcase
  end

  always_comb begin
    // defaults
    n_prer  = prer;
    n_en    = en;
    n_ien   = ien;
    n_txr   = txr;
    n_rxr   = rxr;
    n_rxack = rxack;
    n_busy  = busy;
    n_al    = al;
    n_tip   = tip;
    n_if    = iflag;
    n_dat   = dat_o;
    n_stage = stage;
    n_ph    = ph;
    n_pc    = pc;
    n_bcnt  = bcnt;
    n_sh    = sh;
    n_held  = held;
    n_cmd   = cmd;
    n_scl   = scl_o;
    n_sda   = sda_o;
    access  = cyc_i && stb_i && !ack_o;
    bstart  = scl_i && sda_prev && !sda_i;
    bstop   = scl_i && !sda_prev && sda_i;
    tick    = (pc == prer);
    lost    = 1'b0;
    fin     = 1'b0;
    q0v     = 1'b1;
    q2v     = 1'b1;

    // bus-observed BUSY
    if (bstart)     n_busy = 1'b1;
    else if (bstop) n_busy = 1'b0;

    // host register access
    if (access) begin
      n_dat = rmux;
      if (we_i) begin
        case (adr_i)
          3'd0: n_prer[7:0]  = dat_i;
          3'd1: n_prer[15:8] = dat_i;
          3'd2: begin
            n_en  = dat_i[7];
            n_ien = dat_i[6];
          end
          3'd3: n_txr = dat_i;
          3'd4: begin
            if (dat_i[0]) n_if = 1'b0;   // IACK
            if (en && (dat_i[5] || dat_i[4] || dat_i[6])) begin
              n_cmd.sta = dat_i[7];
              n_cmd.sto = dat_i[6];
              n_cmd.rd  = dat_i[5];
              n_cmd.wr  = dat_i[4];
              n_cmd.ack = dat_i[3];
              if (dat_i[7])        n_al = 1'b0;
              if (dat_i[5] || dat_i[4]) n_tip = 1'b1;
              n_sh   = txr;
              n_bcnt = 3'd0;
              n_pc   = 16'd0;
              n_ph   = 2'd0;
              if (dat_i[7]) begin
                n_stage = S_START;
                if (!held) n_ph = 2'd1;  // fresh start: bus already released
              end
              else if (dat_i[4]) n_stage = S_WBIT;
              else if (dat_i[5]) n_stage = S_RBIT;
              else               n_stage = S_STOP;
            end
          end
          default: ;
        endcase
      end
    end

    // data/control value for current stage
    case (stage)
      S_START: begin q0v = 1'b1; q2v = 1'b0; end
      S_WBIT:  begin q0v = sh[7]; q2v = sh[7]; end
      S_RBIT:  begin q0v = 1'b1; q2v = 1'b1; end
      S_ACK:   begin q0v = cmd.rd ? cmd.ack : 1'b1; q2v = q0v; end
      S_STOP:  begin q0v = 1'b0; q2v = 1'b1; end
      default: begin q0v = 1'b1; q2v = 1'b1; end
    endcase

    // bus line drive (registered next value from current state)
    if (stage == S_IDLE) begin
      if (!held) begin
        n_scl = 1'b1;
        n_sda = 1'b1;
      end
    end else begin
      case (ph)
        2'd0: begin n_scl = 1'b0; n_sda = q0v; end
        2'd1: begin n_scl = 1'b1; end
        2'd2: begin n_scl = 1'b1; n_sda = q2v; end
        default: begin n_scl = 1'b0; n_sda = q2v; end
      endcase
    end

    // bit-level engine
    if (stage != S_IDLE) begin
      if (bstop && (stage != S_STOP)) lost = 1'b1;
      n_pc = pc + 16'd1;
      case (ph)
        2'd0: begin
          if (tick) begin
            n_ph = 2'd1;
            n_pc = 16'd0;
          end
        end
        2'd1: begin
          if (!scl_i) n_pc = 16'd0;
          else if (tick) begin
            if (scl_i) begin
              n_ph = 2'd2;
              n_pc = 16'd0;
            end else begin
              n_pc = pc;
            end
          end
        end
        2'd2: begin
          if (tick) begin
            n_pc = 16'd0;
            if (stage == S_WBIT && sda_o && !sda_i) lost = 1'b1;
            if (stage == S_ACK && cmd.rd && cmd.ack && !sda_i) lost = 1'b1;
            if (stage == S_RBIT) begin
              n_sh = {sh[6:0], sda_i};
              if (bcnt == 3'd7) n_rxr = {sh[6:0], sda_i};
            end
            if (stage == S_ACK && cmd.wr) n_rxack = sda_i;
            if (stage == S_STOP) fin = 1'b1;
            else                 n_ph = 2'd3;
          end
        end
        default: begin
          if (tick) begin
            n_ph = 2'd0;
            n_pc = 16'd0;
            case (stage)
              S_START: begin
                n_stage = cmd.wr ? S_WBIT : S_RBIT;
                n_bcnt  = 3'd0;
              end
              S_WBIT: begin
                n_sh = {sh[6:0], 1'b0};
                if (bcnt == 3'd7) n_stage = S_ACK;
                else              n_bcnt  = bcnt + 3'd1;
              end
              S_RBIT: begin
                if (bcnt == 3'd7) n_stage = S_ACK;
                else              n_bcnt  = bcnt + 3'd1;
              end
              S_ACK: begin
                if (cmd.sto) n_stage = S_STOP;
                else         fin = 1'b1;
              end
              default: ;
            endcase
          end
        end
      endcase

      if (fin) begin
        n_stage = S_IDLE;
        n_tip   = 1'b0;
        n_if    = 1'b1;
        n_held  = !cmd.sto;
      end

      if (lost) begin
        n_stage = S_IDLE;
        n_tip   = 1'b0;
        n_al    = 1'b1;
        n_if    = 1'b1;
        n_held  = 1'b0;
        n_scl   = 1'b1;
        n_sda   = 1'b1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      pc      <= 16'd0;
      en      <= 1'b0;
      ien     <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      iflag   <= 1'b0;
      held    <= 1'b0;
      sda_prev <= 1'b1;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      sh      <= 8'h00;
      dat_o   <= 8'h00;
      ack_o   <= 1'b0;
      bcnt    <= 3'd0;
      ph      <= 2'd0;
      stage   <= S_IDLE;
      cmd     <= '0;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
    end else begin
      prer     <= n_prer;
      pc       <= n_pc;
      en       <= n_en;
      ien      <= n_ien;
      rxack    <= n_rxack;
      busy     <= n_busy;
      al       <= n_al;
      tip      <= n_tip;
      iflag    <= n_if;
      held     <= n_held;
      sda_prev <= sda_i;
      txr      <= n_txr;
      rxr      <= n_rxr;
      sh       <= n_sh;
      dat_o    <= n_dat;
      ack_o    <= access;
      bcnt     <= n_bcnt;
      ph       <= n_ph;
      stage    <= n_stage;
      cmd      <= n_cmd;
      scl_o    <= n_scl;
      sda_o    <= n_sda;
    end
  end

  always_comb begin
    inta_o = iflag & ien;
  end

endmodule
